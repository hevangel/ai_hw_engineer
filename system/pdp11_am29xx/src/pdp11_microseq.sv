`timescale 1ns/1ps
// Am2910 microsequencer, control store and the four mapping PROMs.
//
// The control word leaves through a pipeline register in pdp11_am29xx.sv;
// the Am2910 computes the address of the word after the one executing. The
// disp field chooses what drives the Am2910 D inputs: the word's own next
// field, or one of the mapping PROMs (instruction bits 15-6, the 0000xx /
// 0002xx sub-map, the source mode or the destination mode), or a shift
// count from the ALU result (LDCT for the EIS shift loops). JMAP, CJS and
// CJP then dispatch or call through it.
//
// A bus abort (odd address or bus timeout) disables the Am2910 outputs (OE)
// and the abort vector, microaddress 002, is driven onto the microaddress
// bus instead. While reset is asserted the store is held at 000.
`ifndef PDP11_MICROSEQ_SV
`define PDP11_MICROSEQ_SV

module pdp11_microseq (
    input  logic                    clk_i,
    input  logic                    rst_n_i,
    input  pdp11_uc_pkg::pdp11_uc_t uc_i,
    input  logic                    cond_i,
    input  logic                    abort_i,
    input  logic [15:0]             ir_i,      // instruction (IR, or the word being loaded)
    input  logic [5:0]              cnt_i,     // shift count from the ALU (EIS)
    output pdp11_uc_pkg::pdp11_uc_t uc_o,
    output logic [9:0]              addr_o
);

  `include "pdp11_defs.svh"

  logic [11:0] micro_addr, seq_d;
  logic [9:0]  op_addr, sub_addr, src_addr, dst_addr, d10;

  pdp11_opmap  opmap  (.i_i(ir_i[15:6]), .addr_o(op_addr));
  pdp11_submap submap (.i_i({ir_i[7], ir_i[5:0]}), .addr_o(sub_addr));
  pdp11_srcmap srcmap (.i_i(ir_i[11:9]), .addr_o(src_addr));
  pdp11_dstmap dstmap (.i_i(ir_i[5:3]), .addr_o(dst_addr));

  always_comb begin
    unique case (uc_i.disp)
      DISP_OP:  d10 = op_addr;
      DISP_SUB: d10 = sub_addr;
      DISP_SRC: d10 = src_addr;
      DISP_DST: d10 = dst_addr;
      DISP_CNT: d10 = {4'd0, cnt_i};
      default:  d10 = uc_i.next;
    endcase
  end
  assign seq_d = {2'b00, d10};

  amd_am2910 sequencer (
      .cp_i(clk_i),
      .instruction_i(uc_i.seq),
      .d_i(seq_d),
      .cc_n_i(~(cond_i ^ uc_i.cc_inv)),
      .ccen_n_i(1'b0),
      .ci_i(1'b1),
      .rld_n_i(1'b1),
      .oe_n_i(abort_i),
      .y_o(micro_addr),
      .y_oe_o(),
      .full_n_o(),
      .pl_n_o(),
      .map_n_o(),
      .vect_n_o()
  );

  assign addr_o = !rst_n_i ? 10'h000 : (abort_i ? 10'h002 : micro_addr[9:0]);

  pdp11_uc store (
      .addr_i(addr_o),
      .word_o(uc_o)
  );

endmodule

`endif
