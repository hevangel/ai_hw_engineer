// Am29520 lockstep testbench wrapper: flat pin-level interface for the
// C++ vector driver (see tb_am29520_driver.cpp for the vector format).
module tb_top #(
  parameter bit VARIANT_9521 = 1'b0
) (
  input  logic       clk_i,
  input  logic [7:0] d_i,
  input  logic       i1_i,
  input  logic       i0_i,
  input  logic       s1_i,
  input  logic       s0_i,
  input  logic       oe_i,
  output logic [7:0] y_o,
  output logic       y_oe_o
);

  amd_am29520 #(.VARIANT_9521(VARIANT_9521)) dut (.*);

  // power-up state: the model defines an all-zero register file (no
  // reset pin; spec ledger). Verilator zero-fills every register,
  // which is exactly that state.
endmodule
