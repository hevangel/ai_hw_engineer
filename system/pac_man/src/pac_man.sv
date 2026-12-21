// Namco / Midway Pac-Man (1980) functional arcade board.
//
// Wires the repository zilog_z80 (3.072 MHz, IM 2) to the board: ROM, work
// RAM, videoram/colorram, sprite control RAM, memory-mapped I/O at
// 0x5000-0x50FF, the tilemap/sprite video pipeline, the Namco WSG sound
// generator and the vblank watchdog. One rising edge is one implementation
// step; every bus transfer completes in one step (bus_ready_i tied high), the
// Z80 design's functional bus contract. Source: spec/spec.md.
module pac_man (
    input  logic        clk,
    input  logic        rst_n,
    // Operator/host controls (same contract as the Altair / Space Invaders
    // boards). Freeze stalls the bus (ready=0): the core parks in its wait
    // state with every transaction field and architectural register preserved.
    input  logic        run_sw,
    input  logic        step_sw,
    input  logic        reset_sw,
    input  logic        freeze,
    // Raw input-port bytes from the host.
    input  logic [7:0]  in0,
    input  logic [7:0]  in1,
    input  logic [7:0]  dsw,
    // Host video windows.
    input  logic [9:0]  host_vram_addr,
    output logic [7:0]  host_vram_rdata,
    input  logic [9:0]  host_color_addr,
    output logic [7:0]  host_color_rdata,
    // Host full-memory debug window (0x0000-0x4FFF).
    input  logic [15:0] host_mem_addr,
    output logic [7:0]  host_mem_rdata,
    // Host framebuffer window (64512 pixels, 24-bit RGB).
    input  logic [15:0] host_fb_addr,
    output logic [23:0] host_fb_rdata,
    // Sound output (4-bit DAC mix) and device observables.
    output logic [3:0]  audio_out,
    output logic        irq_enable,
    output logic        sound_enable,
    output logic        flip_screen,
    output logic        lamp1,
    output logic        lamp2,
    output logic        coin_lockout,
    // Observables.
    output logic        running,
    output logic        halted,
    output logic        fault,
    output logic [15:0] cpu_pc,
    output logic [15:0] cpu_sp,
    output logic [63:0] cpu_regs,
    output logic [63:0] cpu_alt,
    output logic [15:0] cpu_ix,
    output logic [15:0] cpu_iy,
    output logic [7:0]  cpu_i,
    output logic [7:0]  cpu_r,
    output logic [7:0]  cpu_flags,
    output logic        retired,
    output logic [31:0] cycle_count,
    output logic [31:0] instruction_count,
    output logic [31:0] frame_count,
    output logic [31:0] interrupt_count,
    output logic [31:0] watchdog_reset_count
);
    localparam logic [15:0] FRAME_CYCLES = 16'd51200;  // 3.072 MHz / 60 Hz
    localparam logic [15:0] INT_VBL      = 16'd46080;  // vblank interrupt
    localparam logic [4:0]  WATCHDOG_FRAMES = 5'd16;   // ~267 ms at 60 Hz
    logic [7:0] irq_vector;  // MAME pacman_portmap: OUT to port 00h

    // Core reset: power-on, operator RESET, or the watchdog.
    logic [1:0]  reset_cnt;
    logic        watchdog_fire;
    logic        core_rst_n;
    logic        irq_pend;
    assign core_rst_n = rst_n && (reset_cnt == 2'd0) && !watchdog_fire;

    // Run/step machinery: bus_ready_i gates every transfer. run_sw keeps the
    // bus ready (core executes); single-step asserts ready for exactly one
    // retired instruction, then parks the core with all state preserved.
    logic stepping;
    wire  bus_go = (run_sw || stepping) && !freeze;

    logic bus_req, bus_write, bus_io, bus_intack;
    logic [15:0] bus_addr;
    logic [7:0]  bus_wdata, bus_rdata;
    logic        core_halted, core_retire, core_fault;
    wire bus_xfer = core_rst_n && bus_req && bus_go;
    // Board peripherals decode memory cycles; Z80 port 00h programs the IRQ vector.
    wire mmio = !bus_io && bus_addr[15:8] == 8'h50;
    wire mem_xfer = bus_xfer && !bus_io && !mmio;

    logic [15:0] core_pc, core_sp;
    logic [63:0] core_regs, core_alt;
    logic [15:0] core_ix, core_iy;
    logic [7:0]  core_i, core_r;
    logic unused_cpu_m1, unused_cpu_iff1;
    logic [1:0] unused_cpu_im;
    logic [15:0] unused_cpu_wz;
    zilog_z80 cpu (
        .clk, .rst_n(core_rst_n),
        .bus_ready_i(bus_go),
        .bus_rdata_i(bus_rdata),
        .int_i(irq_pend),
        .nmi_i(1'b0),
        .bus_req_o(bus_req),
        .bus_write_o(bus_write),
        .bus_io_o(bus_io),
        .bus_intack_o(bus_intack),
        .bus_addr_o(bus_addr),
        .bus_wdata_o(bus_wdata),
        .halt_o(core_halted),
        .bus_m1_o(unused_cpu_m1), .iff1_o(unused_cpu_iff1),
        .im_o(unused_cpu_im), .wz_o(unused_cpu_wz),
        .retire_o(core_retire),
        .fault_o(core_fault),
        .pc_o(core_pc),
        .sp_o(core_sp),
        .regs_o(core_regs),
        .alt_o(core_alt),
        .ix_o(core_ix),
        .iy_o(core_iy),
        .i_o(core_i),
        .r_o(core_r)
    );

    // ---------------------------------------------------------------- memory
    logic        mem_we;
    logic [15:0] mem_waddr;
    logic [7:0]  mem_wdata;
    logic [7:0]  ram_cpu_rdata, host_mem_read;
    logic [9:0]  v_tile_addr, v_color_addr;
    logic [7:0]  v_tile_data, v_color_data;
    pac_man_memory mem (
        .clk,
        .cpu_addr(bus_addr), .cpu_rdata(ram_cpu_rdata),
        .waddr(mem_waddr), .wdata(mem_wdata), .we(mem_we),
        .host_vram_addr(host_vram_addr), .host_vram_rdata(host_vram_rdata),
        .host_color_addr(host_color_addr), .host_color_rdata(host_color_rdata),
        .video_tile_addr(v_tile_addr), .video_tile_rdata(v_tile_data),
        .video_color_addr(v_color_addr), .video_color_rdata(v_color_data),
        .dbg_addr(host_mem_addr), .dbg_rdata(host_mem_read)
    );
    assign host_mem_rdata = host_mem_read;

    // ---------------------------------------------------------------- memory
    // mapped I/O (0x5000-0x50FF).
    logic        io_we;
    logic [7:0]  io_rdata;
    logic        sound_wr;
    logic [5:0]  sound_addr;
    logic [7:0]  sound_wdata;
    logic        sprite_wr;
    logic [2:0]  sprite_index;
    logic        sprite_is_x;
    logic [7:0]  sprite_data;
    logic        watchdog_clear;
    logic        unused_coin_counter_pulse;
    pac_man_io io (
        .clk, .rst_n(core_rst_n),
        .addr(bus_addr), .wdata(bus_wdata), .we(io_we),
        .in0, .in1, .dsw, .rdata(io_rdata),
        .irq_enable, .sound_enable, .flip_screen, .lamp1, .lamp2,
        .coin_lockout, .coin_counter_pulse(unused_coin_counter_pulse),
        .sound_wr(sound_wr), .sound_addr(sound_addr), .sound_wdata(sound_wdata),
        .sprite_wr(sprite_wr), .sprite_index(sprite_index), .sprite_is_x(sprite_is_x),
        .sprite_data(sprite_data), .watchdog_clear(watchdog_clear)
    );
    assign io_we = bus_xfer && mmio && bus_write;

    // Sprite x/y from the I/O write events (0x5060-0x506F).
    logic [63:0] sprite_x, sprite_y;
    logic [63:0] sprite_ctrl, sprite_pal;
    always_ff @(posedge clk) begin
        if (sprite_wr) begin
            if (sprite_is_x)  sprite_x[{sprite_index, 3'b000} +: 8]  <= sprite_data;
            else              sprite_y[{sprite_index, 3'b000} +: 8]  <= sprite_data;
        end
        // Sprite control/palette latched from memory writes to 0x4FF0-0x4FFF.
        if (mem_xfer && bus_write && bus_addr >= 16'h4ff0 && bus_addr <= 16'h4fff) begin
            if (bus_addr[0])  sprite_pal [{bus_addr[3:1], 3'b000} +: 8] <= bus_wdata;
            else              sprite_ctrl[{bus_addr[3:1], 3'b000} +: 8] <= bus_wdata;
        end
    end

    // ---------------------------------------------------------------- video
    logic frame_start;
    logic unused_frame_done, unused_frame_valid;
    pac_man_video video (
        .clk, .rst_n, .frame_start_i(frame_start),
        .sprite_y(sprite_y), .sprite_x(sprite_x),
        .sprite_ctrl(sprite_ctrl), .sprite_pal(sprite_pal),
        .video_tile_addr(v_tile_addr), .video_tile_rdata(v_tile_data),
        .video_color_addr(v_color_addr), .video_color_rdata(v_color_data),
        .fb_addr(host_fb_addr), .fb_rdata(host_fb_rdata),
        .frame_done_o(unused_frame_done), .frame_valid_o(unused_frame_valid)
    );

    // ---------------------------------------------------------------- sound
    pac_man_wsg wsg (
        .clk, .rst_n, .sound_enable(sound_enable),
        .sound_wr(sound_wr), .sound_addr(sound_addr), .sound_wdata(sound_wdata),
        .audio_out(audio_out)
    );

    // ---------------------------------------------------------------- bus mux
    always_comb begin
        if (bus_intack && bus_req)        bus_rdata = irq_vector;
        else if (mmio)                    bus_rdata = io_rdata;
        else if (bus_io)                  bus_rdata = 8'hff;
        else                              bus_rdata = ram_cpu_rdata;
    end

    // ---------------------------------------------------------------- timing
    logic [15:0] frame_cycle;
    logic [4:0]  wd_frames;

    always_ff @(posedge clk) begin
        retired <= 1'b0;
        mem_we  <= 1'b0;

        if (!rst_n) begin
            reset_cnt <= 2'd0;
            irq_vector <= 8'h00;
            watchdog_fire <= 1'b0;
            stepping <= 1'b0;
            irq_pend <= 1'b0;
            frame_cycle <= 16'd0;
            frame_count <= 32'd0;
            interrupt_count <= 32'd0;
            watchdog_reset_count <= 32'd0;
            cycle_count <= 32'd0;
            instruction_count <= 32'd0;
            running <= 1'b0;
            wd_frames <= 5'd0;
            mem_waddr <= 16'd0;
            mem_wdata <= 8'd0;
        end else begin
            cycle_count <= cycle_count + 32'd1;
            if (core_retire) begin
                instruction_count <= instruction_count + 32'd1;
                retired <= 1'b1;
            end
            running <= run_sw;
            halted <= core_halted;
            fault <= core_fault;

            // Reset: 3-clock core reset (operator or watchdog).
            if (watchdog_fire) begin
                watchdog_fire <= 1'b0;
                wd_frames <= 5'd0;
                reset_cnt <= 2'd3;
                watchdog_reset_count <= watchdog_reset_count + 32'd1;
                stepping <= 1'b0;
                irq_pend <= 1'b0;
                frame_cycle <= 16'd0;
            end else if (reset_sw && reset_cnt == 2'd0) begin
                reset_cnt <= 2'd3;
                stepping <= 1'b0;
                irq_pend <= 1'b0;
                frame_cycle <= 16'd0;
            end else if (reset_cnt != 2'd0) begin
                reset_cnt <= reset_cnt - 2'd1;
            end

            // Video/interrupt timing runs only while the CPU executes.
            if (bus_go) begin
                if (frame_cycle == FRAME_CYCLES - 16'd1) begin
                    frame_cycle <= 16'd0;
                    frame_count <= frame_count + 32'd1;
                    if (wd_frames != WATCHDOG_FRAMES)
                        wd_frames <= wd_frames + 5'd1;
                end else begin
                    frame_cycle <= frame_cycle + 16'd1;
                end
                // Vblank: assert the IM 2 interrupt; it stays pending until
                // the Z80 acknowledges.
                if (frame_cycle == INT_VBL && irq_enable) begin
                    irq_pend <= 1'b1;
                end
            end
            if (wd_frames == WATCHDOG_FRAMES) watchdog_fire <= 1'b1;

            if (!core_rst_n) irq_vector <= 8'h00;
            else if (bus_xfer && bus_io && bus_write && bus_addr[7:0] == 8'h00)
                irq_vector <= bus_wdata;

            if (!irq_enable) irq_pend <= 1'b0;
            // Acknowledge clears the pending interrupt (transfer completed).
            if (bus_xfer && bus_intack) begin
                irq_pend <= 1'b0;
                interrupt_count <= interrupt_count + 32'd1;
            end

            // Watchdog clear from I/O.
            if (watchdog_clear) wd_frames <= 5'd0;

            // Single step: assert ready for exactly one retired instruction.
            if (step_sw && !run_sw && !stepping && !core_halted && !core_fault &&
                reset_cnt == 2'd0)
                stepping <= 1'b1;
            if (stepping && core_retire)
                stepping <= 1'b0;

            // CPU writes land here on the following edge (one-edge landing).
            if (mem_xfer && bus_write) begin
                mem_we <= 1'b1;
                mem_waddr <= bus_addr;
                mem_wdata <= bus_wdata;
            end
        end
    end

    // Video starts a new frame at vblank.
    assign frame_start = (frame_cycle == INT_VBL);

    assign cpu_pc = core_pc;
    assign cpu_sp = core_sp;
    assign cpu_regs = core_regs;
    assign cpu_alt = core_alt;
    assign cpu_ix = core_ix;
    assign cpu_iy = core_iy;
    assign cpu_i = core_i;
    assign cpu_r = core_r;
    assign cpu_flags = core_regs[15:8];
endmodule
