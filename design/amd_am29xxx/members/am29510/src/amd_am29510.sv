// amd_am29510.sv — AMD Am29510(A)/L510 16 x 16-bit multiplier/accumulator
//
// Functional contract: the Am29510 one-page PRELIMINARY chapter (1986
// Am29500 Family Handbook, page 131, Order # 03563C; see
// ../references/README.md) plus the LMA1010/2010 datasheet (Logic
// Devices) — described by its manufacturer as replacing the AMD
// Am29510 — supplies the detailed contract (Table 1 preload truth
// table, input/output format tables, pin descriptions). A high-speed
// 16 x 16 MAC: X and Y input registers, a control register (TC, RND,
// ACC, SUB/ADD) clocked by the OR gate of CLKX and CLKY, the exact
// per-mode 32-bit product zero-filled (TC=0) or sign-extended (TC=1)
// to 35 bits, RND adding a 2^15-weight bit (the LSP MSB), the 35-bit
// accumulator (3-bit XTP + 16-bit MSP + 16-bit LSP) with LOAD
// (PREL=0, ACC=0) / ADD (PREL=0, ACC=1, SUB/ADD=0) / SUBTRACT
// (PREL=0, ACC=1, SUB/ADD=1) / PRELOAD (PREL=1, per-section gated by
// the respective LEx/OEx pin HIGH) committed at the rising CLKp edge,
// and three bidirectional 35-bit-wide three-state ports whose
// dual-function LEx/OEx pins are active-LOW output enables when PREL=0
// and active-HIGH preload enables when PREL=1 (Table 1's OUT/Z/PL
// rows).
//
// All combinational outputs read the pre-edge register state. There is
// no reset pin; power-up is modeled as all-zero (spec ledger).

`default_nettype none

module amd_am29510 (
    input  wire        clkx_i,    // X register clock (OR-gates the ctrl reg)
    input  wire        clky_i,    // Y register clock (OR-gates the ctrl reg)
    input  wire        clkp_i,    // accumulator/output register clock
    input  wire [15:0] x_i,       // multiplicand data
    input  wire [15:0] y_i,       // multiplier data
    input  wire        tc_i,      // two's complement: HIGH TC, LOW unsigned
    input  wire        rnd_i,     // round control (registered)
    input  wire        acc_i,     // accumulate (registered)
    input  wire        sub_i,     // subtract/add select (registered)
    input  wire        prel_i,    // preload mode (combinational)
    input  wire        le_x_i,    // XTP section: OE (PREL=0) / preload (PREL=1)
    input  wire        le_m_i,    // MSP section: OE (PREL=0) / preload (PREL=1)
    input  wire        le_l_i,    // LSP section: OE (PREL=0) / preload (PREL=1)
    input  wire [2:0]  p_xtp_i,   // XTP port pad input (preload source)
    input  wire [15:0] p_msp_i,   // MSP port pad input (preload source)
    input  wire [15:0] p_lsp_i,   // LSP port pad input (preload source)
    // three-state port pad splits
    output logic [2:0]  p_xtp_o,
    output logic        p_xtp_oe_o,
    output logic [15:0] p_msp_o,
    output logic        p_msp_oe_o,
    output logic [15:0] p_lsp_o,
    output logic        p_lsp_oe_o
`ifdef FORMAL
    ,
    output wire [34:0] form_acc_o,
    output wire [15:0] form_x_o,
    output wire [15:0] form_y_o
`endif
);

    // ------------------------------------------------------------------
    // Registers (power-up all-zero; no reset pin — spec ledger)
    // ------------------------------------------------------------------
    logic [15:0] x_q, y_q;
    logic        tc_q, rnd_q, acc_q, sub_q;
    logic [2:0]  xtp_q;
    logic [15:0] msp_q, lsp_q;

    // ------------------------------------------------------------------
    // Multiplier array: exact 32-bit product of the registered
    // operands per the registered TC mode. The two multiplies are
    // isolated in typed wires (a ternary mixing signed and unsigned
    // multiply branches corrupts the signed context in yosys
    // elaboration).
    // ------------------------------------------------------------------
    wire signed [15:0] sx = $signed(x_q);
    wire signed [15:0] sy = $signed(y_q);
    wire signed [31:0] prod_tc = sx * sy;
    wire [31:0] prod_uu = x_q * y_q;
    logic [31:0] prod;
    always_comb begin
        prod = tc_q ? prod_tc[31:0] : prod_uu[31:0];
    end

    // 35-bit extension: TC=1 sign-extends, TC=0 zero-fills
    logic [34:0] ext;
    always_comb begin
        if (tc_q) begin
            ext = {{3{prod[31]}}, prod[31:0]};
        end else begin
            ext = {3'b0, prod};
        end
    end

    // Round: registered RND adds 2^15 (the LSP MSB)
    logic [34:0] prod_r;
    always_comb begin
        prod_r = ext + (rnd_q ? 35'h000008000 : 35'b0);
    end

    // ------------------------------------------------------------------
    // Accumulator next value: LOAD / ADD / SUBTRACT at the CLKp edge;
    // PREL=1 loads from the P ports per the LE pins.
    // ------------------------------------------------------------------
    logic [34:0] acc_q35;
    logic [34:0] acc_nxt;
    always_comb begin
        acc_q35 = {xtp_q, msp_q, lsp_q};
        if (!acc_q) begin
            acc_nxt = prod_r;                 // Load
        end else if (sub_q) begin
            acc_nxt = prod_r - acc_q35;       // Subtract: product - accumulator (03563B)
        end else begin
            acc_nxt = acc_q35 + prod_r;       // Add
        end
    end

    always_ff @(posedge clkx_i) begin
        x_q <= x_i;
    end

    // the control register is clocked by the OR gate of CLKX and CLKY
    // (one-pager: "clocked whenever the X or Y input registers are
    // clocked"; block-diagram OR gate)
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
            xtp_q <= acc_nxt[34:32];
            msp_q <= acc_nxt[31:16];
            lsp_q <= acc_nxt[15:0];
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
            p_msp_o = 16'b0;
            p_lsp_o = 16'b0;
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
    assign form_acc_o = acc_q35;
    assign form_x_o = x_q;
    assign form_y_o = y_q;
`include "amd_am29510_props.sv"
`endif

endmodule

`default_nettype wire
