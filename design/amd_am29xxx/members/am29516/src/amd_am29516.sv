// amd_am29516.sv — AMD Am29516(A)/29L516 16 x 16-bit parallel multiplier
//
// Functional contract: the Am29C516A/Am29C517A datasheet (Publication #
// 09130 Rev B, February 1988; see ../references/README.md) — the CMOS
// part documents the same architecture as the bipolar Am29516 (1986
// Am29500 Family Handbook, ADVANCED INFORMATION). This module is the
// independent-clock variant (CLKX, CLKY, CLKM, CLK L); the single-
// clock Am29517 (CLK + active-LOW ENX/ENY/ENP) is the sibling member.
//
// Structure: two 17-bit input registers (operand + registered mode
// control XM/YM), a multiplier array producing the exact 32-bit
// product (TC x TC -> TC, unsigned x unsigned -> unsigned, mixed ->
// TC), a combinational format-adjust path (FA HIGH = full 32-bit
// product; FA LOW = the 31-bit product left-shifted one bit with the
// product sign replicated in the LSP MSB), a registered RND that adds
// 0x8000 to the (adjusted) product word (format adjust happens before
// rounding), two 16-bit output registers (MSP/LSP) with FT
// feedthrough, and the two three-state ports: the multiplexed product
// port (MSPSEL LOW = MSP for MPY16HJ compatibility, HIGH = LSP; OEP
// active LOW) and the LSP routed to the Y port (OEL active LOW).
//
// Data enters the registers on the positive clock edges; all
// combinational outputs read the pre-edge register state. There is no
// reset pin; power-up is modeled as all-zero (spec ledger).

`default_nettype none

module amd_am29516 (
    input  wire        clkx_i,    // X register (+ X_M, RND) clock
    input  wire        clky_i,    // Y register (+ Y_M, RND) clock
    input  wire        clkm_i,    // MSP register clock
    input  wire        clkl_i,    // LSP register clock
    input  wire [15:0] x_i,       // multiplicand data
    input  wire        xm_i,      // X mode: LOW unsigned, HIGH TC
    input  wire [15:0] y_i,       // Y I/O pad input
    input  wire        ym_i,      // Y mode
    input  wire        rnd_i,     // round control (registered)
    input  wire        fa_i,      // format adjust: HIGH full product
    input  wire        ft_i,      // feedthrough: HIGH = transparent
    input  wire        msp_sel_i, // product mux: LOW = MSP, HIGH = LSP
    input  wire        oep_i,     // product port enable (active LOW)
    input  wire        oel_i,     // Y-port LSP enable (active LOW)
    // product port pad split (three-state)
    output logic [15:0] p_o,
    output logic        p_oe_o,
    // Y port pad split (three-state LSP output)
    output logic [15:0] y_o,
    output logic        y_oe_o
`ifdef FORMAL
    ,
    output wire [15:0] form_x_o,
    output wire [15:0] form_y_o,
    output wire        form_xm_o,
    output wire        form_ym_o,
    output wire        form_rnd_o,
    output wire [15:0] form_msp_o,
    output wire [15:0] form_lsp_o
`endif
);

    // ------------------------------------------------------------------
    // Registers (power-up all-zero; no reset pin — spec ledger)
    // ------------------------------------------------------------------
    logic [15:0] x_q, y_q, msp_q, lsp_q;
    logic        xm_q, ym_q, rnd_q;

    // ------------------------------------------------------------------
    // Multiplier array: exact 32-bit product of the registered
    // operands per their registered mode controls.
    // ------------------------------------------------------------------
    logic signed [31:0] prod;
    always_comb begin
        if (xm_q && ym_q) begin
            prod = $signed(x_q) * $signed(y_q);
        end else if (xm_q) begin
            prod = $signed(x_q) * $signed({1'b0, y_q});
        end else if (ym_q) begin
            prod = $signed({1'b0, x_q}) * $signed(y_q);
        end else begin
            prod = x_q * y_q;
        end
    end

    // ------------------------------------------------------------------
    // Format adjust (combinational FA pin) then rounding (registered
    // RND): "format adjust takes place on a product before it is
    // rounded". FA=0: MSP = P32[30:15] (value doubled), LSP =
    // {P32[31], P32[14:0]} (sign bit replicated in the LSP MSB).
    // RND adds 0x8000 — a binary one in the LSP MSB — so the MSP
    // rounds on the carry.
    // ------------------------------------------------------------------
    logic [31:0] shifted;
    logic [31:0] rounded;
    logic [15:0] msp_c, lsp_c;
    always_comb begin
        if (fa_i) begin
            shifted = prod;
        end else begin
            shifted = {prod[30:15], prod[31], prod[14:0]};
        end
        rounded = shifted + (rnd_q ? 32'h0000_8000 : 32'b0);
        msp_c = rounded[31:16];
        lsp_c = rounded[15:0];
    end

    // ------------------------------------------------------------------
    // Output registers with FT feedthrough
    // ------------------------------------------------------------------
    logic [15:0] msp_vis, lsp_vis;
    always_comb begin
        msp_vis = ft_i ? msp_c : msp_q;
        lsp_vis = ft_i ? lsp_c : lsp_q;
    end

    always_ff @(posedge clkx_i) begin
        x_q <= x_i;
        xm_q <= xm_i;
    end

    // the control register (RND) is clocked by the OR of CLKX and CLKY
    // — the block diagram's OR gate ("entered whenever either input
    // register is clocked")
    logic clk_ctrl;
    always_comb begin
        clk_ctrl = clkx_i | clky_i;
    end
    always_ff @(posedge clk_ctrl) begin
        rnd_q <= rnd_i;
    end

    always_ff @(posedge clky_i) begin
        y_q <= y_i;
        ym_q <= ym_i;
    end

    always_ff @(posedge clkm_i) begin
        msp_q <= msp_c;
    end

    always_ff @(posedge clkl_i) begin
        lsp_q <= lsp_c;
    end

    // ------------------------------------------------------------------
    // Ports (three-state pad split)
    // ------------------------------------------------------------------
    always_comb begin
        p_oe_o = ~oep_i;
        p_o = msp_sel_i ? lsp_vis : msp_vis;
        y_oe_o = ~oel_i;
        y_o = lsp_vis;
    end

`ifdef FORMAL
    assign form_x_o = x_q;
    assign form_y_o = y_q;
    assign form_xm_o = xm_q;
    assign form_ym_o = ym_q;
    assign form_rnd_o = rnd_q;
    assign form_msp_o = msp_q;
    assign form_lsp_o = lsp_q;
`include "amd_am29516_props.sv"
`endif

endmodule

`default_nettype wire
