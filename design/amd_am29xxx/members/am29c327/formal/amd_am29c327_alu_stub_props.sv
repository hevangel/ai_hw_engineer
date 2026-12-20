// Symbolic $anyseq abstraction of amd_am29c327_alu for wrapper formal proofs
// (routing, dual-edge RT/ST capture, 1/2-pipe MAC mux, flags/pads).
// The ALU combinational datapath itself is verified independently by 50,000
// differential vectors against scripts/generate_oracle.py.
module amd_am29c327_alu (
  input  logic [29:0] instr,
  input  logic [15:0] mode_i,
  input  logic [63:0] pw, qw, tw,
  input  logic        pp, qp, tp,
  input  logic        t_ov_valid,
  input  logic [63:0] t_ov_word,
  input  logic        t_ov_prec,
  output logic [71:0] res
);
  (* anyseq *) logic [71:0] sym_res;
  assign res = sym_res;
endmodule
