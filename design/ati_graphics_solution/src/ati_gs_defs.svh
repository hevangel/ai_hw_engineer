// Shared definitions for the ATI Graphics Solution model, included inside
// module bodies (Yosys does not accept package types on ports).
// Display modes, spec section 4.2.
/* verilator lint_off UNUSEDPARAM */
localparam logic [3:0] MODE_MDA_TEXT   = 4'd0;  // MDA text (9-dot) or 132-column mono (8-dot)
localparam logic [3:0] MODE_HGC        = 4'd1;  // Hercules 720x348 graphics
localparam logic [3:0] MODE_CGA_TEXT   = 4'd2;  // CGA 80/132-column text (8-dot)
localparam logic [3:0] MODE_CGA_TEXT40 = 4'd3;  // CGA 40-column text (16-dot, doubled)
localparam logic [3:0] MODE_CGA_320    = 4'd4;  // CGA 320x200x4
localparam logic [3:0] MODE_CGA_640    = 4'd5;  // CGA 640x200x2
localparam logic [3:0] MODE_PL_320     = 4'd6;  // Plantronics 320x200x16
localparam logic [3:0] MODE_PL_640     = 4'd7;  // Plantronics 640x200x4
localparam logic [3:0] MODE_ATI16      = 4'd8;  // ATI 640x200x16
/* verilator lint_on UNUSEDPARAM */

// ATI control register bits, spec section 5.3. All bits are listed for
// documentation; bits 7, 2 and 1 are stored but drive no logic.
// ASSUMPTION: ctl[1] is stored only, no timing lock (spec A3).
/* verilator lint_off UNUSEDPARAM */
localparam int CTL_COLOR_MAP = 7;
localparam int CTL_MONO_MAP  = 6;
localparam int CTL_EMULATION = 5;
localparam int CTL_132_COLOR = 4;
localparam int CTL_132_MONO  = 3;
localparam int CTL_MONO_ON_RGB = 2;
localparam int CTL_UNLOCK    = 1;
/* verilator lint_on UNUSEDPARAM */

// CGA 4-colour palette entry (spec 4.2 "Plantronics 640x200x4" / CGA).
// sel is 3D9h bits [5:0] (palette set, intensity, colour 0).
function automatic logic [3:0] cga_palette(input logic [1:0] idx,
                                           input logic [5:0] sel,
                                           input logic       bw);
    logic [2:0] base;
    unique case (idx)
        2'd1: base = bw ? 3'd3 : (sel[5] ? 3'd3 : 3'd2);
        2'd2: base = bw ? 3'd4 : (sel[5] ? 3'd5 : 3'd4);
        default: base = bw ? 3'd7 : (sel[5] ? 3'd7 : 3'd6);
    endcase
    if (idx == 2'd0) cga_palette = sel[3:0];
    else             cga_palette = {sel[4], base};
endfunction
