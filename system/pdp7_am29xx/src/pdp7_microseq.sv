`timescale 1ns/1ps
// Am2910 microsequencer, control store and the two mapping PROMs.
//
// Address map:
//   0x000-0x0FF reset, fetch, indirect, interrupt and shared subroutines
//   0x100-0x17F 16 opcode slots (IR[17:14]), 8 words each
//   0x180-0x1BF 8 EAE command slots (IR[8:6]), 8 words each
//   0x200-      handler bodies
//   0x0F8       power-up vector (JZ)
`ifndef PDP7_MICROSEQ_SV
`define PDP7_MICROSEQ_SV

module pdp7_microseq (
    input  logic                  clk_i,
    input  logic                  rst_n_i,
    input  pdp7_uc_pkg::pdp7_uc_t uc_i,
    input  logic                  cond_i,
    input  logic [17:0]           ir_i,
    output pdp7_uc_pkg::pdp7_uc_t uc_o,
    output logic [11:0]           addr_o
);

  logic [11:0] seq_d, micro_addr;

  always_comb begin
    unique case (uc_i.seq_disp)
      2'd1:    seq_d = 12'h100 | {5'd0, ir_i[17:14], 3'b000};
      2'd2:    seq_d = 12'h180 | {6'd0, ir_i[8:6], 3'b000};
      default: seq_d = uc_i.next;
    endcase
  end

  amd_am2910 sequencer (
      .cp_i(clk_i),
      .instruction_i(uc_i.seq),
      .d_i(seq_d),
      .cc_n_i(~(cond_i ^ uc_i.cc_inv)),
      .ccen_n_i(1'b0),
      .ci_i(1'b1),
      .rld_n_i(1'b1),
      .oe_n_i(1'b0),
      .y_o(micro_addr),
      .y_oe_o(),
      .full_n_o(),
      .pl_n_o(),
      .map_n_o(),
      .vect_n_o()
  );

  // The Am2910 has no reset pin: while reset is asserted the store is held at
  // the power-up vector (JZ), which clears the stack and jumps to word 0.
  assign addr_o = rst_n_i ? micro_addr : 12'h0F8;

  pdp7_uc store (
      .addr_i(addr_o),
      .word_o(uc_o)
  );

endmodule

`endif
