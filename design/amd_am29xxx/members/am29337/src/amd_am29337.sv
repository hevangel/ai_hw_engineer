// amd_am29337.sv — AMD Am29337 16-bit bounds checker
//
// Contract: AMD 1988 Am29C300/29300 Data Book, "Am29337 16-Bit Bounds
// Checker" (Publication # 08546 Rev B, Issue Date June 1987; data
// book pages 3-104..3-114). Tables 1/2, the block diagram and the
// WF023040 loading waveform were verified against page renders — see
// ../references/README.md and the spec ledger.
//
// Two 16-bit limit registers (lower L, upper U) loaded from the D bus
// on CP rising edges with active-HIGH load enables (WF023040: EN high
// across the sampled CP edge). Two combinational comparators qualify
// the D input against the stored limits, signed (two's complement)
// when SIGNED is high and unsigned when low. CO_L chains the overall
// "L < D" predicate (the carry relaxes L < D to L <= D for equality
// propagation from lower slices, Table 1); CO_U chains "D < U"
// symmetrically; OOB = !(CO_L & CO_U) per Table 2 / the block
// diagram's NAND gate. Cascadable per Figure 1: the least significant
// slice's CO_L/CO_U feed the next slice's CI_L/CI_U and the most
// significant slice presents the overall outputs.
//
// There is no reset pin; power-up is modeled as all-zero (spec
// ledger).

`default_nettype none

module amd_am29337 (
    input  wire        cp,
    input  wire [15:0] d_i,
    input  wire        enl_i,     // active-HIGH lower-limit load enable
    input  wire        enu_i,     // active-HIGH upper-limit load enable
    input  wire        signed_i,  // 1 = two's complement compare
    input  wire        cil_i,     // cascade carry, lower comparison
    input  wire        ciu_i,     // cascade carry, upper comparison
    output logic       col_o,     // 1 = L < D (L <= D when CI_L = 1)
    output logic       cou_o,     // 1 = D < U (D <= U when CI_U = 1)
    output logic       oob_o      // out of bounds = !(CO_L & CO_U)
`ifdef FORMAL
    ,
    output wire [15:0] form_l_o,
    output wire [15:0] form_u_o
`endif
);

    logic [15:0] l_q, u_q;

    always_ff @(posedge cp) begin
        if (enl_i) begin
            l_q <= d_i;
        end
        if (enu_i) begin
            u_q <= d_i;
        end
    end

    // comparisons: SIGNED selects two's complement vs unsigned
    logic lt_l, le_l, lt_u, le_u;
    always_comb begin
        if (signed_i) begin
            lt_l = $signed(l_q) <  $signed(d_i);
            le_l = $signed(l_q) <= $signed(d_i);
            lt_u = $signed(d_i) <  $signed(u_q);
            le_u = $signed(d_i) <= $signed(u_q);
        end else begin
            lt_l = l_q <  d_i;
            le_l = l_q <= d_i;
            lt_u = d_i <  u_q;
            le_u = d_i <= u_q;
        end
    end

    // Table 1: the carry relaxes the strict comparison to non-strict
    always_comb begin
        col_o = cil_i ? le_l : lt_l;
        cou_o = ciu_i ? le_u : lt_u;
        // Table 2 / block-diagram NAND: out of bounds unless both
        // comparator results show the input inside the bounds
        oob_o = !(col_o && cou_o);
    end

`ifdef FORMAL
    assign form_l_o = l_q;
    assign form_u_o = u_q;
`include "amd_am29337_props.sv"
`endif

endmodule

`default_nettype wire
