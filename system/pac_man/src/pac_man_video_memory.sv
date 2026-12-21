// External character ROM, color PROMs, and framebuffer for the video pipeline.
`ifdef SYNTHESIS
(* blackbox *)
`endif
module pac_man_video_memory (
    input  logic         clk,
    input  logic [98:0]  row_addr,
    output logic [143:0] row_data,
    input  logic [7:0]   color_map_addr,
    output logic [3:0]   tile_palette_index,
    input  logic [4:0]   palette_index,
    output logic [7:0]   palette_color,
    input  logic         fb_we,
    input  logic [15:0]  fb_waddr,
    input  logic [23:0]  fb_wdata,
    input  logic [15:0]  fb_addr,
    output logic [23:0]  fb_rdata
);
`ifndef SYNTHESIS
    localparam int PIXELS = 288 * 224;

    logic [7:0] char_rom [0:4095];
    logic [3:0] color_map[0:255];
    logic [7:0] palette  [0:31];
    logic [23:0] fb [0:PIXELS-1];
    string char_image, cmap_image, pal_image;

    for (genvar port = 0; port < 9; port++) begin : character_read
        wire [11:0] first_byte = {row_addr[11*port +: 11], 1'b0};
        assign row_data[16*port +: 16] = {char_rom[first_byte + 12'd1], char_rom[first_byte]};
    end

    assign tile_palette_index = color_map[color_map_addr];
    assign palette_color = palette[palette_index];
    assign fb_rdata = fb[fb_addr];

    always_ff @(posedge clk) begin
        if (fb_we)
            fb[fb_waddr] <= fb_wdata;
    end

    initial begin
        for (int i = 0; i < 4096; i++) char_rom[i] = 8'hff;
        for (int i = 0; i < 256; i++) color_map[i] = i[3:0];
        for (int i = 0; i < 32; i++) palette[i] = 8'h00;
        for (int i = 0; i < PIXELS; i++) fb[i] = 24'h000000;
        if ($value$plusargs("char=%s", char_image))
            $readmemh(char_image, char_rom);
        if ($value$plusargs("cmap=%s", cmap_image))
            $readmemh(cmap_image, color_map);
        if ($value$plusargs("pal=%s", pal_image))
            $readmemh(pal_image, palette);
    end
`endif
endmodule
