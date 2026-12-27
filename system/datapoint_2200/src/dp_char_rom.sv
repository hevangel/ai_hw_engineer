// 5x7 character generator in place of the ZA5607/ZA5608 ROM pair.
//
// ASSUMPTION: the original ROM contents have not been found. The glyphs are
// ordinary 5x7 ASCII shapes, not a copy of Datapoint's. Column 0 is leftmost
// and bit 0 the top dot. Codes without a graphic are blank.
module dp_char_rom (
    input  logic [6:0] code,
    input  logic [2:0] column,
    output logic [6:0] dots
);
    logic [34:0] glyph;     // {column 0, ..., column 4}

    always_comb begin
        unique case (code)
`include "dp_font.svh"
            default: glyph = 35'd0;
        endcase
        unique case (column)
            3'd0:    dots = glyph[34:28];
            3'd1:    dots = glyph[27:21];
            3'd2:    dots = glyph[20:14];
            3'd3:    dots = glyph[13:7];
            3'd4:    dots = glyph[6:0];
            default: dots = 7'd0;
        endcase
    end
endmodule
