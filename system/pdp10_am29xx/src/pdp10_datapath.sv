`timescale 1ns/1ps
// Nine Am2901 slices as the KA10's 36-bit arithmetic unit.
//
// Bit numbering: y[35] is DEC bit 0 (the sign), y[0] is DEC bit 35. Slice 0
// holds y[3:0], slice 8 holds y[35:32]. The carry chain ripples from slice 0
// up; the top slice's carry out is CRY0 (carry out of bit 0) and its
// overflow output is CRY0 xor CRY1 (carry into bit 0).
//
// Shifts use the slices' own shift multiplexers (destination codes 4-7).
// Between slices the RAM and Q shift pins are chained; at the ends the glue
// supplies the fill bit chosen by the microword:
//   up shift   (RAMU/RAMQU): RAM fill enters y[0], Q fill enters q[0]
//   down shift (RAMD/RAMQD): RAM fill enters y[35], Q fill enters q[35]
// Both fills use the live slice outputs. The Q register loads at the rising
// edge from the slices' Q master latch, which closes before the A/B latches
// reopen, and the RAM write happens in the low phase. Falling-edge copies of
// the RAM shift-out bits (rmsb_q_o, rlsb_q_o) remain for the sequencer's
// conditions, which are sampled at the rising edge outside the slices (see
// the race rule in pdp10_am29xx.sv).
`ifndef PDP10_DATAPATH_SV
`define PDP10_DATAPATH_SV

module pdp10_datapath (
    input  logic                    clk_i,
    input  logic                    rst_n_i,
    input  pdp10_uc_pkg::pdp10_uc_t uc_i,
    input  logic [35:0]             d_i,
    input  logic                    cn_i,
    input  logic                    f1_i,
    input  logic                    f3_i,
    input  logic                    f2_i,
    output logic [35:0]             y_o,
    output logic                    cy0_o,
    output logic                    ovr_o,
    output logic                    rmsb_o,
    output logic                    rlsb_o,
    output logic                    qmsb_o,
    output logic                    qlsb_o,
    output logic                    rmsb_q_o,
    output logic                    rlsb_q_o
);

  `include "pdp10_defs.svh"

  logic [3:0] y_slice [0:8];
  logic [8:0] cn4_vec, cn_chain, ovr_vec;
  logic [8:0] r0_out, r3_out, q0_out, q3_out;
  logic [8:0] r0_in, r3_in, q0_in, q3_in;
  logic [8:0] alu_i;
  logic       up, ram_fill, q_fill;
  logic       rmsb_q, rlsb_q;

  // ALU overrides for the multiply and divide steps (the usual bit-slice
  // practice of letting the Q register's LSB steer the instruction bits):
  //   MULQ: Q[0]=0 turns A+B into 0+B (no add this step)
  //   DIVQ: subtract when the divisor sign (F3) differs from Q[0], else add
  logic [2:0] fn_eff, src_eff;
  logic       sub_step;
  assign sub_step = f3_i ^ q0_out[0];
  always_comb begin
    fn_eff = uc_i.fn;
    src_eff = uc_i.src;
    if (uc_i.alux == ALUX_MULQ && !q0_out[0]) src_eff = SRC_ZB;
    if (uc_i.alux == ALUX_DIVQ) fn_eff = sub_step ? FN_SUBR : FN_ADD;
  end
  assign alu_i = {uc_i.dest, fn_eff, src_eff};
  assign cn_chain[0] = (uc_i.alux == ALUX_DIVQ) ? sub_step : cn_i;
  assign up = (uc_i.dest == DEST_RAMQU) || (uc_i.dest == DEST_RAMU);

  /* verilator lint_off UNOPTFLAT */
  genvar gi;
  generate
    for (gi = 0; gi < 9; gi++) begin : slices
      if (gi > 0) begin : chain
        assign cn_chain[gi] = cn4_vec[gi-1];
        assign r0_in[gi] = r3_out[gi-1];
        assign q0_in[gi] = q3_out[gi-1];
      end
      if (gi < 8) begin : chain_up
        assign r3_in[gi] = r0_out[gi+1];
        assign q3_in[gi] = q0_out[gi+1];
      end
      amd_am2901 slice (
          .cp_i(clk_i),
          .instruction_i(alu_i),
          .a_i(uc_i.a),
          .b_i(uc_i.b),
          .d_i(d_i[gi*4 +: 4]),
          .cn_i(cn_chain[gi]),
          .oe_n_i(1'b0),
          .ram0_i(r0_in[gi]),
          .ram3_i(r3_in[gi]),
          .q0_i(q0_in[gi]),
          .q3_i(q3_in[gi]),
          .y_o(y_slice[gi]),
          .y_oe_o(),
          .ram0_o(r0_out[gi]),
          .ram3_o(r3_out[gi]),
          .q0_o(q0_out[gi]),
          .q3_o(q3_out[gi]),
          .ram0_oe_o(),
          .ram3_oe_o(),
          .q0_oe_o(),
          .q3_oe_o(),
          .cn4_o(cn4_vec[gi]),
          .p_n_o(),
          .g_n_o(),
          .ovr_o(ovr_vec[gi]),
          .f3_o(),
          .zero_o()
      );
      assign y_o[gi*4 +: 4] = y_slice[gi];
    end
  endgenerate

  // End-of-chain fills.
  assign r0_in[0] = ram_fill;
  assign r3_in[8] = ram_fill;
  assign q0_in[0] = q_fill;
  assign q3_in[8] = q_fill;
  /* verilator lint_on UNOPTFLAT */

  // Shift-out bits: up shift leaves at the top (DEC bit 0), down shift at
  // the bottom (DEC bit 35).
  assign rmsb_o = r3_out[8];
  assign rlsb_o = r0_out[0];
  assign qmsb_o = q3_out[8];
  assign qlsb_o = q0_out[0];

  always_comb begin
    unique case (uc_i.rfill)
      RF_ZERO: ram_fill = 1'b0;
      RF_ONE:  ram_fill = 1'b1;
      RF_ROT:  ram_fill = up ? r3_out[8] : r0_out[0];
      RF_QX:   ram_fill = up ? q3_out[8] : q0_out[0];
      RF_SIGN: ram_fill = y_o[35];
      RF_F1:   ram_fill = f1_i;
      RF_F3:   ram_fill = f3_i;
      RF_CY:   ram_fill = cn4_vec[8];
      default: ram_fill = 1'b0;
    endcase
    unique case (uc_i.qfill)
      QF_ZERO:  q_fill = 1'b0;
      QF_ONE:   q_fill = 1'b1;
      QF_ROT:   q_fill = up ? q3_out[8] : q0_out[0];
      QF_RX:    q_fill = up ? r3_out[8] : r0_out[0];
      QF_NOTY0: q_fill = ~y_o[35];
      QF_F1:    q_fill = f1_i;
      QF_Y0:    q_fill = y_o[35];
      QF_NF2:   q_fill = ~f2_i;
      default:  q_fill = 1'b0;
    endcase
  end

  always_ff @(negedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      rmsb_q <= 1'b0;
      rlsb_q <= 1'b0;
    end else begin
      rmsb_q <= r3_out[8];
      rlsb_q <= r0_out[0];
    end
  end

  assign rmsb_q_o = rmsb_q;
  assign rlsb_q_o = rlsb_q;
  assign cy0_o = cn4_vec[8];
  assign ovr_o = ovr_vec[8];

endmodule

`endif
