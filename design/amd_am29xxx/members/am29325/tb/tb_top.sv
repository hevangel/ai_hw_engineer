// Am29325 lockstep testbench wrapper: flat pin-level interface for the
// C++ vector driver (see tb_am29325_driver.cpp for the vector format).
// No FORMAL define here: simulation uses the plain DUT.
module tb_top (
  input  logic        clk,
  input  logic [31:0] r_bus_i,
  input  logic [31:0] s_bus_i,
  input  logic [2:0]  op_i,
  input  logic        i3_i,
  input  logic        i4_i,
  input  logic [1:0]  rnd_i,
  input  logic        proj_i,
  input  logic        ieee_i,
  input  logic        onebus_i,
  input  logic        s1632_i,
  input  logic        ft0_i,
  input  logic        ft1_i,
  input  logic        enr_ni,
  input  logic        ens_ni,
  input  logic        enf_ni,
  input  logic        oe_i,
  output logic [31:0] f_o,
  output logic        f_oe_o,
  output logic [5:0]  flag_o
);

  amd_am29325 dut (.*);

  // power-up state: the model defines an all-zero register file (no
  // reset pin; spec ledger). Verilator zero-fills every register, which
  // is exactly that state, so no initializer block is needed.
endmodule
