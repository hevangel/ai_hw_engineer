// SST-1 card core. The transaction interface is also used by the PCI
// target and by trace playback. Configuration addresses are offsets.
module sst1_card (
    input logic clk, rst_n,
    input logic host_valid, host_cfg, host_write,
    input logic [31:0] host_addr, host_wdata,
    input logic [3:0] host_be,
    output logic host_hit, host_ready,
    output logic [31:0] host_rdata,
    output logic fault, busy,
    output logic fb_valid,
    output logic [18:0] fb_addr,
    output logic [3:0] fb_we,
    output logic [31:0] fb_wdata,
    input logic fb_ready,
    input logic [31:0] fb_rdata,
    output logic tex_valid, tex_write,
    output logic [20:0] tex_addr,
    output logic [31:0] tex_wdata,
    input logic tex_ready,
    input logic [15:0] tex_rdata,
    input logic pixel_ce,
    output logic refresh, fetch,
    output logic [17:0] fetch_addr,
    output logic [19:0] scan_word,
    input logic [15:0] scan_pixel,
    output logic [23:0] rgb,
    output logic de, hsync, vsync, vga_passthrough
);
    logic mem_enable, video_clock;
    logic [7:0] bar;
    logic [31:0] init_enable, config_data;
    logic [3:0] cfg_control;
    assign cfg_control = host_be;
    assign host_hit = host_cfg || (mem_enable && host_addr[31:24] == bar);
    always_comb begin
        case (host_addr[7:0])
            'h00: config_data = 32'h0001_121a;
            'h04: config_data = {30'b0,mem_enable,1'b0};
            'h08: config_data = 32'h00000002;
            'h10: config_data = {bar,24'h000008};
            'h40: config_data = init_enable;
            default: config_data = 0;
        endcase
    end
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            mem_enable <= 0;
            bar <= 'hff;
            init_enable <= 0;
            video_clock <= 0;
        end else if (host_cfg && host_ready && host_write) begin
            case (host_addr[7:0])
                'h04: if (cfg_control[0]) mem_enable <= host_wdata[1];
                'h10: if (cfg_control[3]) bar <= host_wdata[31:24];
                'h40: for (int i=0; i<4; i++)
                    if (cfg_control[i]) init_enable[8*i +: 8] <= host_wdata[8*i +: 8];
                'hc0: video_clock <= 1;
                'he0: video_clock <= 0;
                default: ;
            endcase
        end
    end

    logic pop, push, full, empty, engine_busy, wait_swap;
    logic [5:0] space;
    logic [23:0] head, a;
    logic [31:0] head_data, data;
    logic [3:0] be;
    logic [31:0] init0, init1, init2, init3, init4, porch, dimensions, hs, vs, filter;
    logic [16:0] lfb;
    logic [1:0] displayed, next_buffer;
    logic [7:0] swap_interval, frames;
    logic vblank, retrace, swap_cmd, swap_now;
    logic [12:0] line;
    logic [19:0] page_words;
    logic [20:0] front, back, auxiliary;
    logic [9:0] stride;
    logic [7:0] dac_result;
    logic [31:0] status, reg_data, fbi_data, lfb_data;
    logic [9:0] reg_addr;
    logic dispatch, register_op, init_op, texture_op, selected_fbi, selected_tmu;
    logic fbi_load, tmu_load, fbi_ready, fbi_error, init_load, clear_engine;
    logic upload, upload_ready, read_done, lfb_read, lfb_valid, second, pair, legal;
    logic pixel_valid, pixel_ready, back_buffer, use_texture, tex_result, config_tex;
    logic [9:0] x, y;
    logic [15:0] new_rgb, new_aux, dst_rgb, dst_aux;
    logic rgb_we, aux_we;
    logic [1:0] color_mask, depth_mask;
    logic signed [47:0] s,t,w,dsdx,dtdx,dsdy,dtdy;
    logic [31:0] texel;
    logic [31:0] trex0, trex1;

    sst1_queue queue (
        .clk, .rst_n, .push, .pop, .addr(host_addr[23:0]), .data(host_wdata),
        .be(host_be), .head_addr(head), .head_data, .head_be(be), .empty, .full, .space
    );
    assign busy = !empty || engine_busy || wait_swap;
    logic [6:0] pending_swaps;
    logic enqueue_swap;
    assign enqueue_swap = push && host_addr[23:22] == 0 && host_addr[9:0] == 'h128 &&
                          (host_addr[13:10] == 0 || host_addr[10]) && &host_be;
    always_ff @(posedge clk) begin
        if (!rst_n) pending_swaps <= 0;
        else case ({enqueue_swap,swap_now})
            2'b10: pending_swaps <= pending_swaps + 1'b1;
            2'b01: pending_swaps <= pending_swaps - 1'b1;
            default: ;
        endcase
    end
    assign status = {1'b0,pending_swaps > 7 ? 3'd7 : pending_swaps[2:0],16'hffff,displayed,busy,
                     pixel_valid && use_texture,engine_busy,vblank,space};
    assign push = !host_cfg && host_write && host_ready;
    assign lfb_read = rst_n && host_valid && host_hit && !host_cfg && !host_write &&
                      !busy && host_addr[23:22] == 1;
    always_comb begin
        host_ready = 0;
        host_rdata = 0;
        if (rst_n && host_hit && host_valid) begin
            if (host_cfg) begin
                host_ready = !host_write || !busy;
                host_rdata = config_data;
            end else if (host_write)
                host_ready = !full && (init_enable[1] || !busy);
            else if (host_addr[23:22] == 0 && host_addr[9:0] == 0) begin
                host_ready = 1;
                host_rdata = status;
            end else if (host_addr[23:22] == 0 && host_addr[9:0] == 'h204) begin
                host_ready = 1;
                host_rdata = 32'(line);
            end else if (!busy) begin
                host_ready = !lfb_read || read_done;
                host_rdata = lfb_read ? lfb_data : host_addr[23] ? '1 : reg_data;
            end
        end
    end

    // The alternate bank groups each start value with its two gradients.
    function automatic [9:0] remap(input logic [9:0] addr);
        logic [4:0] n;
        begin
            n = addr[6:2] - 8;
            remap = addr;
            if (addr < 256 && addr[6:2] >= 8)
                remap[6:2] = 5'(8 + (int'(n) / 3) + 8*(int'(n) % 3));
        end
    endfunction
    assign a = empty ? host_addr[23:0] : head;
    assign reg_addr = !empty && a[21] && init3[0] ? remap(a[9:0]) : a[9:0];
    assign data = a[23:22] == 0 && a[20] && init0[3] ?
                  {head_data[7:0],head_data[15:8],head_data[23:16],head_data[31:24]} : head_data;
    assign dispatch = rst_n && !empty && !engine_busy && !wait_swap;
    assign register_op = dispatch && a[23:22] == 0 && &be;
    assign selected_fbi = a[13:10] == 0 || a[10];
    assign selected_tmu = a[13:10] == 0 || a[11];
    assign init_op = reg_addr >= 'h200 && reg_addr <= 'h230;
    assign texture_op = reg_addr >= 'h300 && reg_addr <= 'h380;
    assign init_load = register_op && selected_fbi && init_op && init_enable[0];
    assign swap_cmd = register_op && selected_fbi && reg_addr == 'h128;
    assign fbi_load = register_op && reg_addr < 'h200 && reg_addr != 'h114 &&
                      reg_addr != 'h128 && (selected_fbi ||
                      (selected_tmu && reg_addr < 'h100 && reg_addr[6:2] >= 8 &&
                       reg_addr[4:2] >= 5));
    assign tmu_load = register_op && selected_tmu && texture_op;
    assign upload = dispatch && a[23:21] == 4 && &be;
    assign lfb_valid = dispatch && a[23:22] == 1 && legal && lfb[5:4] < 2;
    assign pop = dispatch && (upload ? upload_ready :
                 lfb_valid ? pixel_ready && (!pair || second) :
                 fbi_load ? fbi_ready : 1'b1);
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            fault <= 0;
            second <= 0;
        end else begin
            if (pop) second <= 0;
            else if (lfb_valid && pixel_ready) second <= 1;
            // Diagnostic sideband only. A rejected write cannot poison the FIFO.
            if (pop && (fbi_error || (a[23:22] == 1 && !lfb_valid) ||
                       (a[23:22] != 1 && !(&be)) || |a[1:0])) fault <= 1;
        end
    end

    assign clear_engine = init_load && reg_addr == 'h210 && data[1];
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // DOSBox Pure power-on register values. Firmware programs the
            // memory stride and surface offsets before drawing.
            init0 <= 'h410; init1 <= 'h201102; init2 <= 'h80000040; init3 <= 'h1e4000;
            init4 <= 1; porch <= (33<<16)|46; dimensions <= (480<<16)|639;
            hs <= (703<<16)|95; vs <= (523<<16)|2;
            lfb <= 0; trex0 <= 0; trex1 <= 0; filter <= 0;
        end else begin
            if (register_op && selected_fbi && reg_addr == 'h114) lfb <= data[16:0];
            if (tmu_load && reg_addr == 'h31c) trex0 <= data;
            if (tmu_load && reg_addr == 'h320) trex1 <= data;
            if (init_load) begin
                case (reg_addr)
                    'h200: init4 <= data;
                    'h208: porch <= data;
                    'h20c: dimensions <= data;
                    'h210: init0 <= data;
                    'h214: init1 <= data;
                    'h218: init2 <= data;
                    'h21c: init3 <= data;
                    'h220: hs <= data;
                    'h224: vs <= data;
                    'h230: filter <= data;
                    default: ;
                endcase
            end
        end
    end
    always_comb begin
        case (reg_addr)
            'h114: reg_data = 32'(lfb);
            'h200: reg_data = init4;
            'h208: reg_data = porch;
            'h20c: reg_data = dimensions;
            'h210: reg_data = init0;
            'h214: reg_data = init1;
            'h218: reg_data = init_enable[2] ? 32'(dac_result) : init2;
            'h21c: reg_data = init3;
            'h220: reg_data = hs;
            'h224: reg_data = vs;
            'h230: reg_data = filter;
            'h31c: reg_data = trex0;
            'h320: reg_data = trex1;
            default: reg_data = fbi_data;
        endcase
    end

    assign stride = {init1[7:4],6'b0};
    assign page_words = {init2[19:11],11'b0};
    assign next_buffer = displayed == (init2[4] ? 2 : 1) ? 0 : displayed + 1'b1;
    assign front = displayed * page_words;
    assign back = next_buffer * page_words;
    assign auxiliary = page_words << 1;
    assign swap_now = (swap_cmd && !data[0]) ||
                      (wait_swap && retrace && 9'(frames)+1 >= 9'(swap_interval));
    always_ff @(posedge clk) begin
        if (!rst_n || clear_engine) begin
            displayed <= 0; frames <= 0;
            wait_swap <= 0; swap_interval <= 0;
        end else begin
            if (init_load && reg_addr == 'h218 && !data[4] && displayed == 2) displayed <= 0;
            if (retrace && frames != 255) frames <= frames + 1'b1;
            if (swap_cmd && data[0]) begin
                wait_swap <= 1;
                swap_interval <= data[8:1];
            end
            if (swap_now) begin
                displayed <= next_buffer;
                frames <= 0;
                wait_swap <= 0;
            end
        end
    end
    assign refresh = init2[22];
    assign vga_passthrough = !init0[0];
    sst1_dac dac (
        .clk, .rst_n, .access(init_load && reg_addr == 'h22c), .read(data[11]),
        .addr(data[10:8]), .data(data[7:0]), .result(dac_result)
    );
    sst1_video video (
        .clk, .rst_n, .pixel_ce(pixel_ce && video_clock), .hold_reset(init1[8]),
        .blank(init1[12]), .h_on(hs[7:0]), .h_off(hs[25:16]), .v_on(vs[11:0]),
        .v_off(vs[27:16]), .h_porch(porch[7:0]), .v_porch(porch[23:16]),
        .width(dimensions[9:0]), .height(dimensions[25:16]), .stride, .base(front),
        .clut_wr(init_load && reg_addr == 'h228 && !init1[8] && data[31:30] == 0),
        .clut_index(data[29:24]), .clut_data(data[23:0]),
        .fetch, .fetch_addr, .scan_word, .scan_pixel, .rgb, .de, .hsync, .vsync, .vblank, .retrace, .line
    );

    assign config_tex = trex1[18] || init3[6];
    sst1_fbi fbi (
        .clk, .rst_n(rst_n && !clear_engine), .wr_valid(fbi_load),
        .wr_targets({selected_tmu,selected_fbi}),
        .wr_ready(fbi_ready), .wr_error(fbi_error), .wr_addr(reg_addr),
        .wr_data(data), .busy(engine_busy), .rd_data(fbi_data),
        .pixel_valid, .pixel_ready, .pixel_x(x), .pixel_y(y),
        .pixel_rgb565(new_rgb), .pixel_aux(new_aux), .rgb_we, .aux_we,
        .back_buffer, .use_texture, .dst_rgb, .dst_aux,
        .texel(init3[6] ? 0 : trex1[18] ? 32'h11 : texel),
        .y_origin(init3[31:22]), .lfb_valid, .lfb_second(second),
        .lfb_offset(a[21:2]), .lfb_be(be), .lfb_mode(lfb), .lfb_pair(pair),
        .lfb_legal(legal), .color_mask, .depth_mask,
        .s, .t, .w, .dsdx, .dtdx, .dsdy, .dtdy
    );
    sst1_tmu tmu (
        .clk, .rst_n, .reg_write(tmu_load), .reg_addr, .data,
        .upload, .upload_addr(a[20:0]), .upload_ready,
        .request(pixel_valid && use_texture && !config_tex), .consume(pixel_ready),
        .x(x[1:0]), .y(y[1:0]), .s, .t, .w, .dsdx, .dtdx, .dsdy, .dtdy,
        .result_valid(tex_result), .texel,
        .mem_valid(tex_valid), .mem_write(tex_write), .mem_addr(tex_addr),
        .mem_wdata(tex_wdata), .mem_ready(tex_ready), .mem_rdata(tex_rdata)
    );
    sst1_memory memory (
        .clk, .rst_n, .front, .back, .auxiliary, .triple(init2[4]), .stride,
        .y_origin(init3[31:22]), .lfb_mode(lfb), .lfb_read, .offset(a[21:2]),
        .read_data(lfb_data), .read_done, .pixel_valid,
        .texture_ready(!use_texture || config_tex || tex_result), .back_buffer,
        .x, .y, .rgb(new_rgb), .aux(new_aux), .rgb_we, .aux_we,
        .color_mask, .depth_mask, .dst_rgb, .dst_aux, .pixel_ready,
        .valid(fb_valid), .addr(fb_addr), .we(fb_we), .wdata(fb_wdata),
        .ready(fb_ready), .rdata(fb_rdata)
    );
endmodule
