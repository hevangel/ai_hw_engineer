`timescale 1ns/1ps
// Am2910 microsequencer, control store and opcode mapping PROM.
//
// The control word leaves through a pipeline register in pdp10_am29xx.sv;
// the Am2910 computes the address of the word after the one executing.
// A word with disp=MAP presents the mapping PROM output (indexed by the
// instruction's opcode field) on the Am2910 D inputs; JMAP then jumps there.
// While reset is asserted the store is held at the power-up vector 0x000.
`ifndef PDP10_MICROSEQ_SV
`define PDP10_MICROSEQ_SV

module pdp10_microseq (
    input  logic                    clk_i,
    input  logic                    rst_n_i,
    input  pdp10_uc_pkg::pdp10_uc_t uc_i,
    input  logic                    cond_i,
    input  logic [8:0]              op_i,
    output pdp10_uc_pkg::pdp10_uc_t uc_o,
    output logic [11:0]             addr_o
);

  logic [11:0] seq_d, micro_addr, map_addr;

  pdp10_map mapper (
      .op_i(op_i),
      .addr_o(map_addr)
  );

  assign seq_d = uc_i.disp ? map_addr : uc_i.next;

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

  assign addr_o = rst_n_i ? micro_addr : 12'h000;

  pdp10_uc store (
      .addr_i(addr_o),
      .word_o(uc_o)
  );

endmodule

`endif
