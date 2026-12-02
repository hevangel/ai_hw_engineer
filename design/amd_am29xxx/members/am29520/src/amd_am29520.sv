// amd_am29520.sv — AMD Am29520 multilevel pipeline register
//
// Functional contract: the HSP9520/9521 datasheet (Harris, February
// 1994) — a pin-for-pin compatible replacement for the AM29520/29521
// per its own description — provides the instruction-control table
// (Table 1) and register-select table (Table 2); the AMD 1986
// Am29500 Family Handbook Am29520/29521 one-page chapter (ADVANCED
// INFORMATION, page 133, Order # 03569A) is the bipolar provenance
// and states the Am29520-vs-29521 difference (see the sibling
// member). See ../references/README.md.
//
// Four 8-bit positive-edge-triggered registers (A1, A2, B1, B2),
// operable as a dual 2-level pipeline or a single 4-level push-only
// stack. Instruction I1 I0:
//   00: single 4-level push — A1<-D, A2<-A1, B1<-A2, B2<-B1
//   01: B pipeline first level — B1<-D; this part also moves
//       B2<-B1 (the Am29521 sibling overwrites, B2 holds)
//   10: A pipeline first level — A1<-D; this part also moves
//       A2<-A1 (the Am29521 sibling overwrites, A2 holds)
//   11: all registers hold
// The output mux (S1 S0: 00->B2, 01->B1, 10->A2, 11->A1) selects
// which register drives Y through the OE (active LOW) buffer. There
// is no reset pin; power-up is modeled as all-zero (spec ledger).

`default_nettype none

module amd_am29520 #(
    parameter bit VARIANT_9521 = 1'b0   // 1 = Am29521 overwrite behavior
) (
    input  wire       clk_i,
    input  wire [7:0] d_i,
    input  wire       i1_i,
    input  wire       i0_i,
    input  wire       s1_i,
    input  wire       s0_i,
    input  wire       oe_i,      // OE: HIGH = Y undriven (active LOW pin)
    // Y port pad split (three-state)
    output logic [7:0] y_o,
    output logic       y_oe_o
`ifdef FORMAL
    ,
    output wire [7:0] form_a1_o,
    output wire [7:0] form_a2_o,
    output wire [7:0] form_b1_o,
    output wire [7:0] form_b2_o
`endif
);

    // ------------------------------------------------------------------
    // Registers (power-up all-zero; no reset pin — spec ledger)
    // ------------------------------------------------------------------
    logic [7:0] a1_q, a2_q, b1_q, b2_q;

    // instruction decode
    logic push4, b_load, a_load;
    always_comb begin
        push4 = (~i1_i) & (~i0_i);         // I1 I0 = 00
        b_load = (~i1_i) & i0_i;           // I1 I0 = 01
        a_load = i1_i & (~i0_i);           // I1 I0 = 10
        // I1 I0 = 11: all registers hold
    end

    always_ff @(posedge clk_i) begin
        if (push4) begin
            a1_q <= d_i;
            a2_q <= a1_q;
            b1_q <= a2_q;
            b2_q <= b1_q;
        end else if (b_load) begin
            if (VARIANT_9521) begin
                b1_q <= d_i;
            end else begin
                b1_q <= d_i;
                b2_q <= b1_q;
            end
        end else if (a_load) begin
            if (VARIANT_9521) begin
                a1_q <= d_i;
            end else begin
                a1_q <= d_i;
                a2_q <= a1_q;
            end
        end
    end

    // ------------------------------------------------------------------
    // Output mux (Table 2: S1 S0 = 00->B2, 01->B1, 10->A2, 11->A1)
    // ------------------------------------------------------------------
    always_comb begin
        y_oe_o = ~oe_i;
        case ({s1_i, s0_i})
            2'b00:   y_o = b2_q;
            2'b01:   y_o = b1_q;
            2'b10:   y_o = a2_q;
            default: y_o = a1_q;
        endcase
    end

`ifdef FORMAL
    assign form_a1_o = a1_q;
    assign form_a2_o = a2_q;
    assign form_b1_o = b1_q;
    assign form_b2_o = b2_q;
`include "amd_am29520_props.sv"
`endif

endmodule

`default_nettype wire
