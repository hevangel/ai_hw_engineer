// SST-1 FBI, normal register bank, rasterizer and fragment interface.
// ASSUMPTION: one command in flight, synchronous reset, no posted writes.
module sst1_fbi (
    input  logic clk, rst_n,
    input  logic wr_valid,
    output logic wr_ready, wr_error,
    input  logic [9:0] wr_addr,
    input  logic [31:0] wr_data,
    output logic busy,
    output logic pixel_valid,
    input  logic pixel_ready,
    output logic [9:0] pixel_x, pixel_y,
    output logic [15:0] pixel_rgb565, pixel_aux,
    output logic rgb_we, aux_we, back_buffer, use_texture,
    input logic [15:0] dst_rgb, dst_aux,
    input logic [31:0] texel,
    input logic [9:0] y_origin,
    output logic signed [47:0] s, t, w, dsdx, dtdx, dsdy, dtdy,
    output logic [31:0] rd_data
);
    localparam logic [9:0] AX = 'h008, AY = 'h00c, BX = 'h010, BY = 'h014,
                           CX = 'h018, CY = 'h01c, TRI = 'h080, FTRI = 'h100,
                           PATH = 'h104, FOG = 'h108, ALPHA = 'h10c,
                           MODE = 'h110, CLIP_X = 'h118, CLIP_Y = 'h11c,
                           NOP = 'h120, FILL = 'h124, FC = 'h12c, ZA = 'h130,
                           KEY = 'h134, STIP = 'h140, C0 = 'h144, C1 = 'h148;
    typedef enum logic [2:0] {IDLE, AREA, AB, BC, CA} setup_t;
    setup_t setup;
    typedef logic signed [15:0] coord_t;
    coord_t ax, ay, bx, by, cx, cy;
    logic [9:0] xmin, xmax, ymin, ymax;
    logic [9:0] left, right, top, bottom, row;
    logic [31:0] path, mode, alpha, c0, c1, stipple, za;
    logic [23:0] chroma, fog_color;
    logic [5:0] fog, fog_index;
    logic [31:0] fog_table [0:31];
    logic [31:0] fog_pair;
    logic [31:0] iter;
    logic [15:0] z, w_depth;
    logic active, row_end, step, draw, triangle, reverse_winding, preparing;
    logic setup_write, fog_write, tri_cmd, write, covered;
    logic signed [47:0] converted;

    assign busy = active || setup != IDLE || preparing;
    assign wr_ready = rst_n && !busy;
    assign tri_cmd = wr_addr == TRI || wr_addr == FTRI;
    assign setup_write = wr_addr < 'h100 && wr_addr[6:0] >= 8;
    assign fog_write = wr_addr >= 'h160 && wr_addr < 'h1e0;
    assign write = wr_valid && wr_ready && !wr_error;
    assign draw = write && (|mode[10:9]) && (tri_cmd || wr_addr == FILL);

    // ASSUMPTION: reject reserved draw buffers and unsupported input selectors.
    always_comb begin
        wr_error = 0;
        if (wr_valid && wr_ready) begin
            case (wr_addr)
                PATH, MODE, CLIP_X, CLIP_Y, ZA, C0, C1, FOG, ALPHA, KEY, STIP, FC, NOP: ;
                TRI, FTRI: wr_error = mode[15] || path[1:0] == 3 || path[3:2] == 3 ||
                                      (mode[18] && mode[4]) || alpha[5];
                FILL: wr_error = mode[15];
                default: wr_error = !(setup_write || fog_write) || |wr_addr[1:0];
            endcase
        end
    end

    sst1_setup convert (.word_in(wr_data), .floating(wr_addr[7]),
                        .index(wr_addr[6:2]), .converted);
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ax <= 0; ay <= 0; bx <= 0; by <= 0; cx <= 0; cy <= 0;
            left <= 0; right <= 0; top <= 0; bottom <= 0;
            mode <= 0; path <= 0; alpha <= 0; c0 <= 0; c1 <= 0; za <= 0;
            fog <= 0; fog_color <= 0; chroma <= 0; stipple <= 0;
        end else if (write) begin
            if (setup_write) begin
                case ({3'b0,wr_addr[6:0]})
                    AX: ax <= converted[15:0];
                    AY: ay <= converted[15:0];
                    BX: bx <= converted[15:0];
                    BY: by <= converted[15:0];
                    CX: cx <= converted[15:0];
                    CY: cy <= converted[15:0];
                    default: ;
                endcase
            end
            case (wr_addr)
                PATH: path <= wr_data;
                MODE: mode <= wr_data;
                CLIP_X: {left, right} <= {wr_data[25:16], wr_data[9:0]};
                CLIP_Y: {top, bottom} <= {wr_data[25:16], wr_data[9:0]};
                C0: c0 <= wr_data;
                C1: c1 <= wr_data;
                ZA: za <= wr_data;
                ALPHA: alpha <= wr_data;
                STIP: stipple <= wr_data;
                FOG: fog <= wr_data[5:0];
                FC: fog_color <= wr_data[23:0];
                KEY: chroma <= wr_data[23:0];
                default: ;
            endcase
        end else if (pixel_valid && pixel_ready && triangle && mode[2] && !mode[12])
            stipple <= {stipple[0],stipple[31:1]};
    end
    // Fog table contents require software initialization.
    always_ff @(posedge clk)
        if (write && fog_write) fog_table[5'(wr_addr[6:2] - 5'd24)] <= wr_data;
    assign fog_pair = fog_table[fog_index[5:1]];

    // Bound the candidate scan by the vertices even if clipping is disabled.
    function automatic [9:0] bound(input coord_t a,b,c, input logic upper,
                                    input logic [9:0] limit);
        coord_t v;
        begin
            v = (upper ? a > b : a < b) ? a : b;
            if (upper ? c > v : c < v) v = c;
            if (v < 0) bound = upper ? 0 : limit;
            else if (v >= 16368) bound = upper ? limit : 1023;
            else if (upper) bound = v[13:4] < limit ? v[13:4] + 1'b1 : limit;
            else bound = v[13:4] > limit ? v[13:4] : limit;
        end
    endfunction
    always_comb begin
        xmin = left; xmax = right; ymin = top; ymax = bottom;
        if (tri_cmd && !busy || triangle && busy) begin
            xmin = bound(ax,bx,cx,0,mode[0] ? left : 0);
            xmax = bound(ax,bx,cx,1,mode[0] ? right : 1023);
            ymin = bound(ay,by,cy,0,mode[0] ? top : 0);
            ymax = bound(ay,by,cy,1,mode[0] ? bottom : 1023);
        end
    end
    sst1_iter attributes (
        .clk, .rst_n, .load(write && setup_write), .index(wr_addr[6:2]),
        .data(converted), .start(draw && tri_cmd), .xmin, .ymin, .ax, .ay,
        .advance(active && triangle && step), .row_end, .adjust(path[26]),
        .preparing, .rgba(iter), .z, .w_depth, .s, .t, .w, .dsdx, .dtdx, .dsdy, .dtdy
    );

    // One determinant unit. Differences need 17 bits, products need 34.
    // ASSUMPTION: use ABC winding, independent of triangleCMD payload.
    coord_t x0, y0, x1, y1, sx, sy;
    logic signed [16:0] dx, dy, px, py;
    logic signed [33:0] det;
    always_comb begin
        case (setup)
            BC: {x0,y0,x1,y1} = {bx,by,cx,cy};
            CA: {x0,y0,x1,y1} = {cx,cy,ax,ay};
            default: {x0,y0,x1,y1} = {ax,ay,bx,by};
        endcase
        sx = setup == AREA ? cx : coord_t'({2'b00, xmin, 4'd8});
        sy = setup == AREA ? cy : coord_t'({2'b00, ymin, 4'd8});
        dx = x1 - x0;
        dy = y1 - y0;
        px = sx - x0;
        py = sy - y0;
        det = dx * py - dy * px;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            setup <= IDLE;
            triangle <= 0;
            reverse_winding <= 0;
        end else begin
            case (setup)
                IDLE: if (draw) begin
                    triangle <= tri_cmd;
                    if (tri_cmd) setup <= AREA;
                end
                AREA: begin
                    reverse_winding <= det < 0;
                    setup <= det == 0 ? IDLE : AB;
                end
                AB: setup <= BC;
                BC: setup <= CA;
                default: setup <= IDLE;
            endcase
        end
    end

    // ASSUMPTION: pixel centers with a top-left tie rule in Y-down space.
    // Normalize each edge inward. A bias of -1 excludes equality exactly.
    logic signed [16:0] nx, ny;
    logic signed [33:0] initial_value;
    assign nx = reverse_winding ? -dx : dx;
    assign ny = reverse_winding ? -dy : dy;
    assign initial_value = (reverse_winding ? -det : det)
                         - ((ny < 0 || (ny == 0 && nx > 0)) ? 34'sd0 : 34'sd1);

    logic [2:0] inside_edge;
    for (genvar i = 0; i < 3; i++) begin : edges
        logic signed [33:0] origin, value;
        logic signed [20:0] x_step, y_step;
        assign inside_edge[i] = value >= 0;
        always_ff @(posedge clk) begin
            // All three banks are initialized before the first triangle step.
            if (setup == setup_t'(int'(AB) + i)) begin
                x_step <= -(ny <<< 4);
                y_step <= nx <<< 4;
                origin <= initial_value;
                value <= initial_value;
            end else if (active && triangle && step) begin
                if (row_end) begin
                    origin <= origin + 34'(y_step);
                    value <= origin + 34'(y_step);
                end else
                    value <= value + 34'(x_step);
            end
        end
    end

    assign covered = !triangle || &inside_edge;
    assign pixel_valid = rst_n && active && !preparing && covered;
    assign step = !preparing && (!pixel_valid || pixel_ready);
    assign pixel_y = mode[17] ? y_origin - row : row;
    assign back_buffer = mode[14];
    assign use_texture = triangle && path[27];
    sst1_walker cursor (
        .clk, .rst_n, .start((draw && wr_addr == FILL) || setup == CA),
        .step, .xmin, .xmax, .ymin, .ymax, .active, .row_end,
        .x(pixel_x), .y(row)
    );

    logic stipple_pass, z_fail, chroma_fail, alpha_fail;
    assign stipple_pass = !mode[2] || (mode[12] ?
                         stipple[{pixel_y[1:0],~pixel_x[2:0]}] : stipple[0]);
    sst1_pixel fragment (
        .triangle, .stipple_pass, .x(pixel_x[1:0]), .y(row[1:0]), .iter, .texel,
        .c0, .c1, .z, .w_depth, .dst_rgb, .dst_aux, .path(path[25:0]),
        .mode(mode[20:0]), .alpha, .fog, .fog_color, .chroma,
        .za_depth(za[15:0]), .za_alpha(za[31:24]), .fog_index,
        .fog_entry(fog_index[0] ? fog_pair[31:16] : fog_pair[15:0]),
        .rgb(pixel_rgb565), .aux(pixel_aux), .rgb_we, .aux_we,
        .z_fail, .chroma_fail, .alpha_fail
    );
    logic [23:0] pixels_in, pixels_out, z_fails, chroma_fails, alpha_fails;
    always_ff @(posedge clk) begin
        if (!rst_n || (write && wr_addr == NOP && wr_data[0])) begin
            pixels_in <= 0; pixels_out <= 0; z_fails <= 0;
            chroma_fails <= 0; alpha_fails <= 0;
        end else if (pixel_valid && pixel_ready) begin
            if (triangle) pixels_in <= pixels_in + 1'b1;
            if (rgb_we || aux_we) pixels_out <= pixels_out + 1'b1;
            if (z_fail) z_fails <= z_fails + 1'b1;
            if (chroma_fail) chroma_fails <= chroma_fails + 1'b1;
            if (alpha_fail) alpha_fails <= alpha_fails + 1'b1;
        end
    end
    always_comb begin
        case (wr_addr)
            PATH: rd_data = path;
            MODE: rd_data = mode;
            CLIP_X: rd_data = {6'b0,left,6'b0,right};
            CLIP_Y: rd_data = {6'b0,top,6'b0,bottom};
            FOG: rd_data = 32'(fog);
            ALPHA: rd_data = alpha;
            'h14c: rd_data = 32'(pixels_in);
            'h150: rd_data = 32'(chroma_fails);
            'h154: rd_data = 32'(z_fails);
            'h158: rd_data = 32'(alpha_fails);
            'h15c: rd_data = 32'(pixels_out);
            default: rd_data = 0;
        endcase
    end
    wire _unused = &{1'b0,za[23:16]};
endmodule
