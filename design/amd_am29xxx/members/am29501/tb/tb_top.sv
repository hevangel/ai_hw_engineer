// Am29501A lockstep testbench wrapper: flat pin-level interface for
// the C++ vector driver (see tb_am29501_driver.cpp for the vector
// format). No FORMAL define here: simulation uses the plain DUT.
module tb_top (
  input  logic        cp,
  input  logic [28:0] i_i,
  input  logic        cin_i,
  input  logic        sein_i,
  input  logic [7:0]  mi_i,
  input  logic [7:0]  dio_i,
  input  logic [7:0]  mio_i,
  output logic [7:0]  dio_o,
  output logic        dio_oe_o,
  output logic [7:0]  mio_o,
  output logic        mio_oe_o,
  output logic        cout_o,
  output logic        p_o,
  output logic        g_o,
  output logic        ovr_o,
  output logic        zero_o,
  output logic        seout_o
);

  amd_am29501a dut (.*);

  // power-up state: the model defines an all-zero register file (no
  // reset pin; spec ledger). Verilator zero-fills every register,
  // which is exactly that state.
endmodule
