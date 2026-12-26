// Pixel enable models the external video clock. The digital RGB boundary
// is before any analog pass-through switching, filtering or load effects.
module sst1_video (
    input logic clk, rst_n, pixel_ce, blank, hold_reset,
    input logic [7:0] h_on, h_porch, v_porch,
    input logic [9:0] h_off, width, height, stride,
    input logic [11:0] v_on, v_off,
    input logic [20:0] base,
    input logic clut_wr,
    input logic [5:0] clut_index,
    input logic [23:0] clut_data,
    output logic fetch,
    output logic [17:0] fetch_addr,
    output logic [19:0] scan_word,
    input logic [15:0] scan_pixel,
    output logic [23:0] rgb,
    output logic de, hsync, vsync, vblank, retrace,
    output logic [12:0] line
);
    logic [10:0] h, hstart, htotal;
    logic [12:0] vstart, vtotal;
    logic [10:0] px;
    logic [12:0] py;
    assign htotal = 11'(h_on) + 11'(h_off) + 2;
    assign vtotal = 13'(v_on) + 13'(v_off);
    assign hstart = 11'(h_porch) + 2;
    assign vstart = 13'(v_porch);
    assign px = h - hstart;
    assign py = line - vstart;
    assign hsync = h > 11'(h_off);
    assign vsync = line >= 13'(v_off);
    assign vblank = line < vstart || py >= 13'(height);
    assign de = rst_n && !hold_reset && !blank && !vblank && !vsync &&
                !hsync && h >= hstart && px <= 11'(width);
    logic [21:0] scan_index;
    assign scan_index = de ? base + 22'(py) * stride + 22'(px) : 22'(base);
    assign scan_word = scan_index[19:0];
    assign retrace = pixel_ce && !hold_reset && h+1'b1 >= htotal &&
                     line + 1'b1 == vstart + 13'(height);

    // Look ahead within the current line. Standard modes have enough
    // horizontal porch to request the first group before display enable.
    logic [10:0] lookahead;
    logic [21:0] future;
    assign lookahead = h + 11'd16 - hstart;
    assign future = base + 22'(py) * stride + 22'(lookahead);
    assign fetch = pixel_ce && rst_n && !hold_reset && !blank && !vblank && !vsync &&
                   lookahead <= 11'(width) && future[1:0] == 0 && future[21:20] == 0;
    assign fetch_addr = future[19:2];

    always_ff @(posedge clk) begin
        if (!rst_n || hold_reset) begin
            h <= 0;
            line <= 0;
        end else if (pixel_ce) begin
            if (h+1'b1 >= htotal) begin
                h <= 0;
                line <= line+1'b1 >= vtotal ? 0 : line+1'b1;
            end else h <= h + 1'b1;
        end
    end

    logic [23:0] table_rgb [0:32];
    logic [23:0] expanded;
    assign expanded = {scan_pixel[15:11],scan_pixel[15:13],
                       scan_pixel[10:5],scan_pixel[10:9],
                       scan_pixel[4:0],scan_pixel[4:2]};
    // ASSUMPTION: linear bypass until software initializes the gamma ramp.
    logic [32:0] loaded;
    always_ff @(posedge clk) begin
        if (!rst_n) loaded <= 0;
        else if (clut_wr && clut_index <= 32) begin
            table_rgb[clut_index] <= clut_data;
            loaded[clut_index] <= 1;
        end
    end
    for (genvar i=0; i<3; i++) begin : channel
        logic [7:0] code, lo, hi;
        logic [5:0] idx;
        logic [10:0] interpolated;
        assign code = expanded[8*i +: 8];
        assign idx = {1'b0,code[7:3]};
        assign lo = table_rgb[idx][8*i +: 8];
        assign hi = table_rgb[idx+1'b1][8*i +: 8];
        assign interpolated = lo * (11'd8 - 11'(code[2:0])) + hi * code[2:0];
        assign rgb[8*i +: 8] = !de || |scan_index[21:20] ? 0 :
            loaded[idx] && loaded[idx+1'b1] ? 8'(interpolated >> 3) : code;
    end
endmodule
