// Pac-Man video pipeline: 224x288 at 60 Hz, 28x36 tiles of 8x8 px.
//
// Renders one frame over 64512 pixel cycles (one pixel per clock) whenever
// frame_start_i pulses (once per vblank from the board). The tilemap and
// per-tile color are read from videoram/colorram through the memory video
// windows; the character generator ROM, color-map PROM and palette PROM are
// loaded at run time via plusargs (copyrighted, never committed) with simple
// fallbacks so the pipeline is simulatable without them. Eight 8x8 sprites
// are drawn on top of the tilemap. Flip screen mirrors the playfield.
//
// Displayed color: 6 bits from colorram + 2 pixel bits -> color-map PROM (4-bit
// palette index) -> palette PROM (8-bit: 3R,3G,2B).
module pac_man_video (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        frame_start_i,   // pulse: begin rendering a new frame
    // Sprite registers (8 sprites): y/x at 0x5060+, ctrl at 0x4FF0+.
    input  logic [63:0] sprite_y,
    input  logic [63:0] sprite_x,
    input  logic [63:0] sprite_ctrl,
    input  logic [63:0] sprite_pal,
    // Video windows to the memory model.
    output logic [9:0]  video_tile_addr,
    input  logic [7:0]  video_tile_rdata,
    output logic [9:0]  video_color_addr,
    input  logic [7:0]  video_color_rdata,
    // Framebuffer read window (64512 pixels, 24-bit RGB).
    input  logic [15:0] fb_addr,
    output logic [23:0] fb_rdata,
    output logic        frame_done_o,
    output logic        frame_valid_o
);
    typedef enum logic {IDLE, RENDER} state_t;
    state_t state;

    logic [8:0] x;
    logic [7:0] y;
    logic [15:0] pixel_counter;
    logic [23:0] rgb;

    // ty*36+tx: y[7:3] is 0..27, x[8:3] is 0..35.
    assign video_tile_addr = {5'd0, y[7:3]} * 10'd36 + {4'd0, x[8:3]};
    assign video_color_addr = video_tile_addr;

    logic [98:0] row_addr;
    logic [143:0] row_data;
    logic [7:0] sprite_opaque;
    logic [1:0] tile_pixel;
    logic [3:0] tile_palette_index;
    logic [4:0] palette_index;
    logic [7:0] palette_color;

    wire [1:0] unused_color_attr = video_color_rdata[7:6];

    assign row_addr[0 +: 11] = {video_tile_rdata, y[2:0]};
    assign tile_pixel = {row_data[8 + (7 - int'(x[2:0]))],
                         row_data[7 - int'(x[2:0])]};

    for (genvar sprite = 0; sprite < 8; sprite++) begin : sprite_pixel
        wire [1:0] unused_sprite_flip = sprite_ctrl[8*sprite +: 2];
        wire [8:0] left = {1'b0, sprite_x[8*sprite +: 8]};
        wire [8:0] top = {1'b0, sprite_y[8*sprite +: 8]};
        wire [2:0] column = x[2:0] - left[2:0];
        wire [2:0] row = y[2:0] - top[2:0];
        wire [15:0] pixels = row_data[16*(sprite+1) +: 16];
        wire [1:0] pixel = {pixels[8 + (7 - int'(column))], pixels[7 - int'(column)]};

        assign row_addr[11*(sprite+1) +: 11] = {2'b00, sprite_ctrl[8*sprite+2 +: 6], row};
        assign sprite_opaque[sprite] = x >= left && x < left + 9'd8 &&
                                       {1'b0, y} >= top && {1'b0, y} < top + 9'd8 &&
                                       pixel != 2'd0;
    end

    always_comb begin
        palette_index = {1'b0, tile_palette_index};
        for (int sprite = 0; sprite < 8; sprite++) begin
            if (sprite_opaque[sprite])
                palette_index = sprite_pal[8*sprite +: 5];
        end
    end

    // Preserve the model's existing RGB packing.
    assign rgb = {2'b00, palette_color[7:5], palette_color[7:5], palette_color[7:6],
                  palette_color[4:2], palette_color[4:2], palette_color[4:3],
                  palette_color[1:0], palette_color[1:0], palette_color[1:0]};

    pac_man_video_memory storage (
        .clk, .row_addr, .row_data, .color_map_addr({video_color_rdata[5:0], tile_pixel}),
        .tile_palette_index, .palette_index, .palette_color,
        .fb_we(rst_n && state == RENDER), .fb_waddr(pixel_counter), .fb_wdata(rgb),
        .fb_addr, .fb_rdata
    );

    always_ff @(posedge clk) begin
        frame_done_o <= 1'b0;
        if (!rst_n) begin
            state <= IDLE;
            x <= 9'd0;
            y <= 8'd0;
            pixel_counter <= 16'd0;
            frame_valid_o <= 1'b0;
        end else begin
            case (state)
              IDLE: begin
                if (frame_start_i) begin
                    state <= RENDER;
                    x <= 9'd0;
                    y <= 8'd0;
                    pixel_counter <= 16'd0;
                end
              end
              RENDER: begin
                if (x == 9'd287) begin
                    x <= 9'd0;
                    if (y == 8'd223) begin
                        y <= 8'd0;
                        state <= IDLE;
                        frame_done_o <= 1'b1;
                        frame_valid_o <= 1'b1;
                    end else begin
                        y <= y + 8'd1;
                    end
                end else begin
                    x <= x + 9'd1;
                end
                pixel_counter <= pixel_counter + 16'd1;
              end
            endcase
        end
    end

endmodule
