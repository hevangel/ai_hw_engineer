`timescale 1ns/1ps
// Five Am2901 slices as a 20-bit datapath with an 18-bit architectural
// boundary. Bits [19:18] are guard bits: a carry or borrow out of bit 17
// appears as bit 18 of the ALU result, which the link logic uses for TAD,
// EAE multiply and divide. Every architectural AC/MQ write that can leave a
// guard bit set is followed by a mask step in the microcode.
//
// Destination code 3 presents F on Y; destination code 2 presents the A-port
// value on Y and still writes F, which the shift network uses: A -> Y ->
// one-place shift -> D -> F -> RAM[B]. The link is a glue flip-flop (as in
// the original machine, where L was a separate flip-flop beside AC); the
// shift network takes it as a fill source and returns the bit shifted out.
`ifndef PDP7_DATAPATH_SV
`define PDP7_DATAPATH_SV

module pdp7_datapath (
    input  logic                  clk_i,
    input  logic                  rst_n_i,
    input  pdp7_uc_pkg::pdp7_uc_t uc_i,
    input  logic [17:0]           ir_i,
    input  logic [17:0]           mb_i,
    input  logic [17:0]           mem_i,
    input  logic [14:0]           pc_i,
    input  logic [14:0]           ea_i,
    input  logic [17:0]           sr_i,
    input  logic [17:0]           jmsw_i,
    input  logic [14:0]           cal20_i,
    input  logic [17:0]           devdata_i,
    input  logic [5:0]            sc_i,
    input  logic                  l_i,
    input  logic                  linit_i,
    input  logic                  t_i,
    input  logic                  cy_i,
    output logic [19:0]           y_o,
    output logic [17:0]           d_o,
    output logic                  shf_lout_o,
    output logic [17:0]           ac_o,
    output logic [17:0]           mq_o
);

  `include "pdp7_defs.svh"

  logic [3:0]  y_slice[0:4];
  logic [19:0] y_bus;
  logic [17:0] d_value;
  logic [19:0] d_bus;
  logic [4:0]  cn4_vec, cn_chain;
  logic [8:0]  alu_i;
  logic [17:0] shf_in, shf_value;
  logic        fill_bit;
  logic [17:0] ac_q, mq_q;
  logic        we, lout, lout_q;

  assign alu_i = {uc_i.dest, uc_i.fn, uc_i.src};
  assign cn_chain[0] = uc_i.cn;

  /* verilator lint_off UNOPTFLAT */
  genvar gi;
  generate
    for (gi = 0; gi < 5; gi++) begin : slices
      if (gi > 0) begin : chain
        assign cn_chain[gi] = cn4_vec[gi-1];
      end
      amd_am2901 slice (
          .cp_i(clk_i),
          .instruction_i(alu_i),
          .a_i({1'b0, uc_i.a}),
          .b_i({1'b0, uc_i.b}),
          .d_i(d_bus[gi*4 +: 4]),
          .cn_i(cn_chain[gi]),
          .oe_n_i(1'b0),
          .ram0_i(1'b0),
          .ram3_i(1'b0),
          .q0_i(1'b0),
          .q3_i(1'b0),
          .y_o(y_slice[gi]),
          .y_oe_o(),
          .ram0_o(),
          .ram3_o(),
          .q0_o(),
          .q3_o(),
          .ram0_oe_o(),
          .ram3_oe_o(),
          .q0_oe_o(),
          .q3_oe_o(),
          .cn4_o(cn4_vec[gi]),
          .p_n_o(),
          .g_n_o(),
          .ovr_o(),
          .f3_o(),
          .zero_o()
      );
      assign y_bus[gi*4 +: 4] = y_slice[gi];
    end
  endgenerate
  /* verilator lint_on UNOPTFLAT */

  // Guard bits 19:18 of the D bus are always zero.
  assign d_bus = {2'b00, d_value};

  assign y_o = y_bus;
  assign d_o = d_value;

  // D-bus source mux (18 bits; guard bits are always zero).
  always_comb begin
    unique case (uc_i.d)
      D_ZERO:    d_value = 18'd0;
      D_ONE:     d_value = 18'd1;
      D_ONES18:  d_value = 18'o777777;
      D_MB:      d_value = mb_i;
      D_MEM:     d_value = mem_i;
      D_EA:      d_value = {3'd0, ea_i};
      D_EA1:     d_value = {3'd0, ea_i[14:13], ea_i[12:0] + 13'd1};
      D_PC:      d_value = {3'd0, pc_i};
      D_IR:      d_value = ir_i;
      D_SR:      d_value = sr_i;
      D_IMM:     d_value = uc_i.imm;
      D_JMSW:    d_value = jmsw_i;
      D_DEVDATA: d_value = devdata_i;
      D_NSC:     d_value = {12'd0, 6'(-sc_i)};
      D_SHF:     d_value = shf_value;
      D_CAL20:   d_value = {3'd0, cal20_i};
      D_CY:      d_value = {17'd0, cy_i};
      default:   d_value = 18'd0;
    endcase
  end

  // One-place shift network. Its input is the A-port value, which the slices
  // present on Y exactly when the destination field is 2; gating on that code
  // keeps Y -> shift -> D -> ALU -> Y free of a combinational loop. The fill
  // sources are the link, the AC/MQ mirrors and the EAE flip-flops, none of
  // which is the register being shifted in the same cycle.
  assign shf_in = (uc_i.dest == DEST_RAMA) ? y_bus[17:0] : 18'd0;

  always_comb begin
    unique case (uc_i.fill)
      FILL_ZERO:  fill_bit = 1'b0;
      FILL_L:     fill_bit = l_i;
      FILL_AC0:   fill_bit = ac_q[0];
      FILL_MQ17:  fill_bit = mq_q[17];
      FILL_LINIT: fill_bit = linit_i;
      FILL_NOT_T: fill_bit = ~t_i;
      default:    fill_bit = 1'b0;
    endcase
    unique case (uc_i.shf)
      SHF_L:   begin shf_value = {shf_in[16:0], fill_bit}; lout = shf_in[17]; end
      SHF_R:   begin shf_value = {fill_bit, shf_in[17:1]}; lout = shf_in[0]; end
      default: begin shf_value = shf_in; lout = 1'b0; end
    endcase
  end

  // Architectural mirrors of AC and MQ, written on the low phase with the
  // slice RAM (exact, because every write passes through a known path: the
  // shift value for destination 2, Y = F for destination 3).
  assign we = (uc_i.dest == DEST_RAMA) || (uc_i.dest == DEST_RAMF);
  always_ff @(negedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      ac_q <= 18'd0;
      mq_q <= 18'd0;
      lout_q <= 1'b0;
    end else begin
      lout_q <= lout;
      if (we) begin
      if (uc_i.b == REG_AC) ac_q <= (uc_i.dest == DEST_RAMA) ? shf_value : y_bus[17:0];
      if (uc_i.b == REG_MQ) mq_q <= (uc_i.dest == DEST_RAMA) ? shf_value : y_bus[17:0];
      end
    end
  end
  // The bit shifted out, held from mid-cycle for the rising-edge link logic.
  assign shf_lout_o = lout_q;
  assign ac_o = ac_q;
  assign mq_o = mq_q;

endmodule

`endif
