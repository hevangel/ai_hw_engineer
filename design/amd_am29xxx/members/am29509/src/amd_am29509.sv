// amd_am29509.sv — AMD Am29509(A)/L509 12 x 12-bit multiplier/accumulator
//
// Functional contract: the Am29C509 datasheet (Publication # 04986 Rev
// E, January 1988; see ../references/README.md) — the CMOS part
// documents the same architecture as the bipolar Am29509 (1986 Am29500
// Family Handbook, ADVANCED INFORMATION). A high-speed 12 x 12 MAC: X
// and Y input registers, a control register (TC, RND, ACC, SUB/ADD)
// clocked by the OR gate of CLKX and CLKY, the exact per-mode 24-bit
// product zero-filled (TC=0) or sign-extended (TC=1) to 27 bits, RND
// adding a 2^11-weight bit (the LSP MSB), the 27-bit accumulator with
// LOAD (PREL=0, ACC=0) / ADD (PREL=0, ACC=1, SUB/ADD=0) / SUBTRACT
// (PREL=0, ACC=1, SUB/ADD=1) / PRELOAD (PREL=1, per-section gated by
// the respective LEx/OEx pin HIGH) committed at the rising CLKp edge,
// and three bidirectional 27-bit-wide three-state ports whose
// dual-function LEx/OEx pins are active-LOW output enables when PREL=0
// and active-HIGH preload enables when PREL=1 (Table 1's Q/Z/PL rows).
//
// All combinational outputs read the pre-edge register state. There is
// no reset pin; power-up is modeled as all-zero (spec ledger).

`default_nettype none

module amd_am29509 (
    input  wire        clkx_i,    // X register clock (OR-gates the ctrl reg)
    input  wire        clky_i,    // Y register clock (OR-gates the ctrl reg)
    input  wire        clkp_i,    // accumulator/output register clock
    input  wire [11:0] x_i,       // multiplicand data
    input  wire [11:0] y_i,       // multiplier data
    input  wire        tc_i,      // two's complement: HIGH TC, LOW unsigned
    input  wire        rnd_i,     // round control (registered)
    input  wire        acc_i,     // accumulate (registered)
    input  wire        sub_i,     // subtract/add select (registered)
    input  wire        prel_i,    // preload mode (combinational)
    input  wire        le_x_i,    // XTP section: OE (PREL=0) / preload (PREL=1)
    input  wire        le_m_i,    // MSP section: OE (PREL=0) / preload (PREL=1)
    input  wire        le_l_i,    // LSP section: OE (PREL=0) / preload (PREL=1)
    input  wire [2:0]  p_xtp_i,   // XTP port pad input (preload source)
    input  wire [11:0] p_msp_i,   // MSP port pad input (preload source)
    input  wire [11:0] p_lsp_i,   // LSP port pad input (preload source)
    // three-state port pad splits
    output logic [2:0]  p_xtp_o,
    output logic        p_xtp_oe_o,
    output logic [11:0] p_msp_o,
    output logic        p_msp_oe_o,
    output logic [11:0] p_lsp_o,
    output logic        p_lsp_oe_o
`ifdef FORMAL
    ,
    output wire [26:0] form_acc_o,
    output wire [11:0] form_x_o,
    output wire [11:0] form_y_o
`endif
);

    // ------------------------------------------------------------------
    // Registers (power-up all-zero; no reset pin — spec ledger)
    // ------------------------------------------------------------------
    logic [11:0] x_q, y_q;
    logic        tc_q, rnd_q, acc_q, sub_q;
    logic [2:0]  xtp_q;
    logic [11:0] msp_q, lsp_q;

    // ------------------------------------------------------------------
    // Multiplier array: exact 24-bit product of the registered
    // operands per the registered TC mode. The two multiplies are
    // isolated in typed wires (a ternary mixing signed and unsigned
    // multiply branches corrupts the signed context in yosys
    // elaboration).
    // ------------------------------------------------------------------
    wire signed [11:0] sx = $signed(x_q);
    wire signed [11:0] sy = $signed(y_q);
    wire signed [23:0] prod_tc = sx * sy;
    wire [23:0] prod_uu = x_q * y_q;
    logic [23:0] prod;
    always_comb begin
        prod = tc_q ? prod_tc[23:0] : prod_uu[23:0];
    end

    // 27-bit extension: TC=1 sign-extends, TC=0 zero-fills
    logic [26:0] ext;
    always_comb begin
        if (tc_q) begin
            ext = {{3{prod[23]}}, prod[23:0]};
        end else begin
            ext = {3'b0, prod};
        end
    end

    // Round: registered RND adds 2^11 (the LSP MSB)
    logic [26:0] prod_r;
    always_comb begin
        prod_r = ext + (rnd_q ? 27'h0000800 : 27'b0);
    end

    // ------------------------------------------------------------------
    // Accumulator next value (Table 2): LOAD / ADD / SUBTRACT at the
    // CLKp edge; PREL=1 loads from the P ports per the LE pins.
    // ------------------------------------------------------------------
    logic [26:0] acc_q27;
    logic [26:0] acc_nxt;
    always_comb begin
        acc_q27 = {xtp_q, msp_q, lsp_q};
        if (!acc_q) begin
            acc_nxt = prod_r;                 // Load
        end else if (sub_q) begin
            acc_nxt = acc_q27 - prod_r;       // Subtract
        end else begin
            acc_nxt = acc_q27 + prod_r;       // Add
        end
    end

    always_ff @(posedge clkx_i) begin
        x_q <= x_i;
    end

    // the control register is clocked by the OR gate of CLKX and CLKY
    // (block diagram: "clocked whenever the X or Y registers are
    // clocked")
    logic clk_ctrl;
    always_comb begin
        clk_ctrl = clkx_i | clky_i;
    end
    always_ff @(posedge clk_ctrl) begin
        tc_q <= tc_i;
        rnd_q <= rnd_i;
        acc_q <= acc_i;
        sub_q <= sub_i;
    end

    always_ff @(posedge clky_i) begin
        y_q <= y_i;
    end

    always_ff @(posedge clkp_i) begin
        if (prel_i) begin
            // preload: per section, gated by the pin HIGH (Table 1)
            if (le_x_i) begin
                xtp_q <= p_xtp_i;
            end
            if (le_m_i) begin
                msp_q <= p_msp_i;
            end
            if (le_l_i) begin
                lsp_q <= p_lsp_i;
            end
        end else begin
            xtp_q <= acc_nxt[26:24];
            msp_q <= acc_nxt[23:12];
            lsp_q <= acc_nxt[11:0];
        end
    end

    // ------------------------------------------------------------------
    // Ports: dual-function pins. PREL=0: active-LOW output enables
    // (LOW = drive the accumulator section). PREL=1: active-HIGH
    // preload enables (HIGH = PL — the buffer is disabled and the pad
    // data is captured at the CLKp edge); LOW with PREL=1 leaves the
    // section Z (Table 1).
    // ------------------------------------------------------------------
    always_comb begin
        if (prel_i) begin
            p_xtp_oe_o = 1'b0;
            p_msp_oe_o = 1'b0;
            p_lsp_oe_o = 1'b0;
            p_xtp_o = 3'b0;
            p_msp_o = 12'b0;
            p_lsp_o = 12'b0;
        end else begin
            p_xtp_oe_o = ~le_x_i;
            p_msp_oe_o = ~le_m_i;
            p_lsp_oe_o = ~le_l_i;
            p_xtp_o = xtp_q;
            p_msp_o = msp_q;
            p_lsp_o = lsp_q;
        end
    end

`ifdef FORMAL
    assign form_acc_o = acc_q27;
    assign form_x_o = x_q;
    assign form_y_o = y_q;
`include "amd_am29509_props.sv"
`endif

endmodule

`default_nettype wire
