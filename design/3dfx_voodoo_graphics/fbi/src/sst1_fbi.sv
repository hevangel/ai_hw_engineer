// SST-1 FBI, normal register bank, constant-color front buffer subset.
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
    output logic [15:0] pixel_rgb565
);
    localparam logic [9:0] AX = 'h008, AY = 'h00c, BX = 'h010, BY = 'h014,
                           CX = 'h018, CY = 'h01c, TRI = 'h080, PATH = 'h104,
                           MODE = 'h110, CLIP_X = 'h118, CLIP_Y = 'h11c,
                           FILL = 'h124, ZA = 'h130, C1 = 'h148;
    typedef enum logic [2:0] {IDLE, AREA, AB, BC, CA} setup_t;
    setup_t setup;
    typedef logic signed [15:0] coord_t;
    coord_t ax, ay, bx, by, cx, cy;
    logic [9:0] xmin, xmax, ymin, ymax;
    logic rgb_enable, clip_enable, mode_ok, c1_pass;
    logic active, row_end, step, draw, triangle, reverse_winding;

    assign busy = active || setup != IDLE;
    assign wr_ready = rst_n && !busy;

    // ASSUMPTION: report unsupported states at draw time and skip the draw.
    always_comb begin
        wr_error = 0;
        if (wr_valid && wr_ready) begin
            case (wr_addr)
                AX, AY, BX, BY, CX, CY, PATH, MODE, CLIP_X, CLIP_Y, ZA, C1: ;
                TRI:  wr_error = !(mode_ok && clip_enable && c1_pass);
                FILL: wr_error = !mode_ok;
                default: wr_error = 1;
            endcase
        end
    end
    assign draw = wr_valid && wr_ready && !wr_error && rgb_enable &&
                  xmin < xmax && ymin < ymax && (wr_addr == FILL || wr_addr == TRI);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            ax <= 0; ay <= 0; bx <= 0; by <= 0; cx <= 0; cy <= 0;
            xmin <= 0; xmax <= 0; ymin <= 0; ymax <= 0;
            pixel_rgb565 <= 0;
            rgb_enable <= 0;
            clip_enable <= 0;
            mode_ok <= 1;
            c1_pass <= 0;
        end else if (wr_valid && wr_ready) begin
            case (wr_addr)
                AX: ax <= wr_data[15:0];
                AY: ay <= wr_data[15:0];
                BX: bx <= wr_data[15:0];
                BY: by <= wr_data[15:0];
                CX: cx <= wr_data[15:0];
                CY: cy <= wr_data[15:0];
                PATH: c1_pass <= wr_data == 2;
                MODE: begin
                    clip_enable <= wr_data[0];
                    rgb_enable <= wr_data[9];
                    mode_ok <= (wr_data & ~32'h201) == 0;
                end
                CLIP_X: {xmin, xmax} <= {wr_data[25:16], wr_data[9:0]};
                CLIP_Y: {ymin, ymax} <= {wr_data[25:16], wr_data[9:0]};
                C1: pixel_rgb565 <= {wr_data[23:19], wr_data[15:10], wr_data[7:3]};
                default: ; // Includes the unused zaColor restore.
            endcase
        end
    end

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
                    triangle <= wr_addr == TRI;
                    if (wr_addr == TRI) setup <= AREA;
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

    // ASSUMPTION: traverse the whole clip and skip uncovered candidates.
    assign pixel_valid = rst_n && active && (!triangle || &inside_edge);
    assign step = !pixel_valid || pixel_ready;
    sst1_walker cursor (
        .clk, .rst_n, .start((draw && wr_addr == FILL) || setup == CA),
        .step, .xmin, .xmax, .ymin, .ymax, .active, .row_end,
        .x(pixel_x), .y(pixel_y)
    );
endmodule
