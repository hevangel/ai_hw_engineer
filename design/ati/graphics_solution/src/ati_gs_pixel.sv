// Pixel generator: maps one displayed character's fetched bytes to the
// colour of dot `p` within it. Purely combinational. Spec section 4.2.
module ati_gs_pixel (
    input  logic [3:0]  mode,       // MODE_* in ati_gs_defs.svh
    input  logic [3:0]  p,          // dot index within the character
    input  logic [7:0]  b0, b1,     // plane A / char+attr bytes
    input  logic [7:0]  b2, b3,     // plane B bytes
    input  logic [7:0]  font,       // character-generator row
    input  logic        de,
    input  logic        cursor,     // CRTC cursor, already blink-gated
    input  logic [4:0]  ra,
    input  logic        char_blink, // blink phase (1 = blinking chars hidden)
    // Whole registers are passed for readability; only some bits matter here.
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [7:0]  mono_mode,  // 3B8h
    input  logic [7:0]  color_mode, // 3D8h
    input  logic [7:0]  color_sel,  // 3D9h
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [3:0]  pix,        // {I,R,G,B}
    output logic        lit         // any colour (monochrome video pin)
);
    `include "ati_gs_defs.svh"

    logic [15:0] word_a, word_b;
    assign word_a = {b0, b1};
    assign word_b = {b2, b3};

    // Helpers -------------------------------------------------------------
    logic [2:0] col8;          // font column for this dot
    logic       font_bit;
    logic [2:0] k8;            // 2-bpp pixel index for 16-dot modes
    logic [1:0] a_pair, b_pair;
    logic [3:0] p_bit;
    always_comb begin
        col8   = (mode == MODE_CGA_TEXT40) ? p[3:1] : p[2:0];
        font_bit = font[3'd7 - col8];
        k8     = (mode == MODE_ATI16) ? p[2:0] : p[3:1];
        a_pair = word_a[5'd15 - {1'b0, k8, 1'b0} -: 2];
        b_pair = word_b[5'd15 - {1'b0, k8, 1'b0} -: 2];
        p_bit  = 4'd15 - p;
    end

    logic mono_side;
    assign mono_side = (mode == MODE_MDA_TEXT) || (mode == MODE_HGC);

    // Monochrome text attributes (IBM MDA rules) ---------------------------
    logic mda_on, mda_int;
    always_comb begin
        logic glyph, underline, blink_off, reverse, blank;
        // 9th column: copy of column 8 for line-drawing codes C0h-DFh.
        if (p[3]) glyph = (b0[7:5] == 3'b110) ? font[0] : 1'b0;
        else      glyph = font[3'd7 - p[2:0]];
        underline = ((b1 & 8'h77) == 8'h01) && (ra == 5'd12);
        blink_off = mono_mode[5] && b1[7] && char_blink;
        reverse   = (b1 & 8'h77) == 8'h70;
        blank     = (b1 & 8'h77) == 8'h00;
        mda_int   = 1'b0;
        if (blank)        mda_on = cursor;
        else if (reverse) mda_on = cursor || !((glyph || underline) && !blink_off);
        else begin
            mda_on  = ((glyph || underline) && !blink_off) || cursor;
            mda_int = b1[3];
        end
    end

    // Colour text ----------------------------------------------------------
    logic [3:0] text_fg, text_bg;
    logic       text_on;
    always_comb begin
        text_fg = b1[3:0];
        text_bg = color_mode[5] ? {1'b0, b1[6:4]} : b1[7:4];
        text_on = (font_bit && !(color_mode[5] && b1[7] && char_blink)) || cursor;
    end

    // Final selection --------------------------------------------------------
    always_comb begin
        pix = 4'd0;
        if (mono_side) begin
            if (de && mono_mode[3]) begin
                if (mode == MODE_HGC) pix = word_a[p_bit] ? 4'b0111 : 4'd0;
                else                  pix = mda_on ? {mda_int, 3'b111} : 4'd0;
            end
        end else if (color_mode[3]) begin
            if (!de) begin
                unique case (mode)
                    MODE_CGA_TEXT, MODE_CGA_TEXT40, MODE_CGA_320, MODE_PL_320:
                        pix = color_sel[3:0];
                    default: pix = 4'd0;
                endcase
            end else begin
                unique case (mode)
                    MODE_CGA_TEXT, MODE_CGA_TEXT40: pix = text_on ? text_fg : text_bg;
                    MODE_CGA_320: pix = cga_palette(a_pair, color_sel[5:0], color_mode[2]);
                    MODE_CGA_640: pix = word_a[p_bit] ? color_sel[3:0] : 4'd0;
                    MODE_PL_320, MODE_ATI16:
                        // Plane A pair = {R,G}, plane B pair = {B,I}.
                        pix = {b_pair[0], a_pair[1], a_pair[0], b_pair[1]};
                    MODE_PL_640:
                        pix = cga_palette({word_b[p_bit], word_a[p_bit]}, color_sel[5:0], color_mode[2]);
                    default: pix = 4'd0;
                endcase
            end
        end
    end
    assign lit = |pix;
endmodule
