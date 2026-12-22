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
    input  logic [7:0]  sprite_y   [0:7],
    input  logic [7:0]  sprite_x   [0:7],
    input  logic [7:0]  sprite_ctrl[0:7],
    input  logic [7:0]  sprite_pal [0:7],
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
    localparam int H_ACTIVE = 288;
    localparam int V_ACTIVE = 224;
    localparam int PIXELS   = H_ACTIVE * V_ACTIVE; // 64512

    // Character generator ROM (256 chars x 16 bytes, 2bpp 8x8), color-map PROM
    // (256 x 4-bit) and palette PROM (32 x 8-bit). Loaded at run time; simple
    // fallbacks below so the pipeline renders without external files.
    logic [7:0] char_rom [0:4095];
    logic [3:0] color_map[0:255];
    logic [7:0] palette  [0:31];
    string char_image, cmap_image, pal_image;

    logic [23:0] fb [0:PIXELS-1];

    typedef enum logic [1:0] {IDLE, RENDER} state_t;
    state_t state;

    logic [8:0]  x;
    logic [7:0]  y;
    logic [16:0] pixel_counter;   // 0..64511
    logic [23:0] rgb;

    always_comb begin
        video_tile_addr  = tile_index[9:0];
        video_color_addr = tile_index[9:0];
    end

    // ty*36+tx: y[7:3] is 0..27, x[8:3] is 0..35.
    logic [10:0] tile_index;
    always_comb tile_index = {3'd0, y[7:3]} * 11'd36 + {5'd0, x[8:3]};

    always_comb begin
        rgb = 24'h000000;
        if (state == RENDER) begin
            logic [7:0] tile_index_byte, color_attr;
            logic [7:0] byte0, byte1;
            logic [1:0] pixel_val;
            logic [7:0] cmap_index;
            logic [3:0] pal_idx;
            tile_index_byte = video_tile_rdata;
            color_attr      = video_color_rdata;
            // Character row: 2 bytes per row (2 bits/pixel).
            byte0 = char_rom[{tile_index_byte, 4'd0} + {y[2:0], 1'd0}];
            byte1 = char_rom[{tile_index_byte, 4'd0} + {y[2:0], 1'd0} + 16'd1];
            // Pixel p within the tile (x[2:0]).
            pixel_val = {byte1[7 - x[2:0]], byte0[7 - x[2:0]]};
            cmap_index = {color_attr[5:0], pixel_val};
            pal_idx    = color_map[cmap_index];
            rgb = {palette[pal_idx][7:5], palette[pal_idx][7:5], palette[pal_idx][7:6],
                   palette[pal_idx][4:2], palette[pal_idx][4:2], palette[pal_idx][4:3],
                   palette[pal_idx][1:0], palette[pal_idx][1:0], palette[pal_idx][1:0]};
            // Sprite overlay (8x8, opaque, drawn last).
            for (int s = 0; s < 8; s = s + 1) begin
                if (x >= sprite_x[s] && x < sprite_x[s] + 8 &&
                    y >= sprite_y[s] && y < sprite_y[s] + 8) begin
                    logic [7:0] st0, st1;
                    logic [1:0] spix;
                    st0 = char_rom[{sprite_ctrl[s] >> 2, 4'd0} + {(y - sprite_y[s]), 1'd0}];
                    st1 = char_rom[{sprite_ctrl[s] >> 2, 4'd0} + {(y - sprite_y[s]), 1'd0} + 16'd1];
                    spix = {st1[7 - (x - sprite_x[s])], st0[7 - (x - sprite_x[s])]};
                    if (spix != 2'd0)
                        rgb = {palette[sprite_pal[s]][7:5], palette[sprite_pal[s]][7:5], palette[sprite_pal[s]][7:6],
                               palette[sprite_pal[s]][4:2], palette[sprite_pal[s]][4:2], palette[sprite_pal[s]][4:3],
                               palette[sprite_pal[s]][1:0], palette[sprite_pal[s]][1:0], palette[sprite_pal[s]][1:0]};
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        frame_done_o <= 1'b0;
        if (!rst_n) begin
            state <= IDLE;
            x <= 9'd0;
            y <= 8'd0;
            pixel_counter <= 17'd0;
            frame_valid_o <= 1'b0;
        end else begin
            case (state)
              IDLE: begin
                if (frame_start_i) begin
                    state <= RENDER;
                    x <= 9'd0;
                    y <= 8'd0;
                    pixel_counter <= 17'd0;
                end
              end
              RENDER: begin
                fb[pixel_counter] <= rgb;
                if (x == H_ACTIVE - 1) begin
                    x <= 9'd0;
                    if (y == V_ACTIVE - 1) begin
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
                pixel_counter <= pixel_counter + 17'd1;
              end
            endcase
        end
    end

    assign fb_rdata = fb[fb_addr];

    initial begin
        for (integer i = 0; i < 4096; i = i + 1) char_rom[i] = 8'hff;   // solid default
        for (integer i = 0; i < 256;  i = i + 1) color_map[i] = i[3:0]; // pass-through
        for (integer i = 0; i < 32;   i = i + 1) palette[i] = 8'h00;
        for (integer i = 0; i < PIXELS; i = i + 1) fb[i] = 24'h000000;
        if ($value$plusargs("char=%s", char_image))
            $readmemh(char_image, char_rom);
        if ($value$plusargs("cmap=%s", cmap_image))
            $readmemh(cmap_image, color_map);
        if ($value$plusargs("pal=%s", pal_image))
            $readmemh(pal_image, palette);
    end
endmodule
