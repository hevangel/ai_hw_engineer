// Am29509 lockstep testbench wrapper: flat pin-level interface for the
// C++ vector driver (see tb_am29509_driver.cpp for the vector format).
module tb_top (
  input  logic        clkx_i,
  input  logic        clky_i,
  input  logic        clkp_i,
  input  logic [11:0] x_i,
  input  wire [11:0]  y_i,
  input  logic        tc_i,
  input  logic        rnd_i,
  input  logic        acc_i,
  input  logic        sub_i,
  input  logic        prel_i,
  input  logic        le_x_i,
  input  logic        le_m_i,
  input  logic        le_l_i,
  input  logic [2:0]  p_xtp_i,
  input  logic [11:0] p_msp_i,
  input  logic [11:0] p_lsp_i,
  output logic [2:0]  p_xtp_o,
  output logic        p_xtp_oe_o,
  output logic [11:0] p_msp_o,
  output logic        p_msp_oe_o,
  output logic [11:0] p_lsp_o,
  output logic        p_lsp_oe_o
);

  amd_am29509 dut (.*);

  // power-up state: the model defines an all-zero register file (no
  // reset pin; spec ledger). Verilator zero-fills every register,
  // which is exactly that state.
endmodule
