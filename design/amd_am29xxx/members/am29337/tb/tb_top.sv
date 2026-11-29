// Am29337 lockstep testbench wrapper: flat pin-level interface for the
// C++ vector driver (see tb_am29337_driver.cpp for the vector format).
module tb_top (
  input  logic        cp,
  input  logic [15:0] d_i,
  input  logic        enl_i, enu_i,
  input  logic        signed_i,
  input  logic        cil_i, ciu_i,
  output logic        col_o, cou_o, oob_o
);

  amd_am29337 dut (.*);

  // power-up state: the model defines an all-zero register file (no
  // reset pin; spec ledger). Verilator zero-fills every register,
  // which is exactly that state.
endmodule
