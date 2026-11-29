// Am29516 lockstep testbench wrapper: flat pin-level interface for the
// C++ vector driver (see tb_am29516_driver.cpp for the vector format).
module tb_top (
  input  logic        clkx_i,
  input  logic        clky_i,
  input  logic        clkm_i,
  input  logic        clkl_i,
  input  logic [15:0] x_i,
  input  logic        xm_i,
  input  logic [15:0] y_i,
  input  logic        ym_i,
  input  logic        rnd_i,
  input  logic        fa_i,
  input  logic        ft_i,
  input  logic        msp_sel_i,
  input  logic        oep_i,
  input  logic        oel_i,
  output logic [15:0] p_o,
  output logic        p_oe_o,
  output logic [15:0] y_o,
  output logic        y_oe_o
);

  amd_am29516 dut (.*);

  // power-up state: the model defines an all-zero register file (no
  // reset pin; spec ledger). Verilator zero-fills every register,
  // which is exactly that state.
endmodule
