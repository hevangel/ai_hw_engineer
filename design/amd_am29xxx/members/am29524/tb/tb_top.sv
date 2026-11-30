module tb_top (
  input  logic       clk_i,
  input  logic [7:0] d_i,
  input  logic       i1_i,
  input  logic       i0_i,
  input  logic       s3_i,
  input  logic       s2_i,
  input  logic       s1_i,
  input  logic       s0_i,
  input  logic       oe_i,
  output logic [7:0] y_o,
  output logic       y_oe_o
);
  amd_am29524 #(.VARIANT_9525(1'b0)) dut (.*);
endmodule
