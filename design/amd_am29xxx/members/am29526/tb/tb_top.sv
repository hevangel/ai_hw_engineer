module tb_top (
  input  logic [10:0] a_i,
  input  logic        e1_n_i,
  input  logic        e2_i,
  input  logic        e3_i,
  output logic [7:0]  f_o,
  output logic        f_oe_o
);
  amd_am29526 #(.IS_COS(1'b0), .IS_LSB(1'b0)) dut (.*);
endmodule
