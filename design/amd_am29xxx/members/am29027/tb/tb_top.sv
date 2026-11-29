// Am29027 lockstep testbench wrapper: flat pin-level interface for the
// C++ vector driver (see tb_am29027_driver.cpp for the vector format).
// The DUT's three-state outputs are exposed with the pad-split
// convention; the bus-level output-enable gating (slave_i/oe_i) is
// inside the DUT.
module tb_top (
  input  wire        clk_i,
  input  wire        reset_n_i,
  input  wire        rw_i,
  input  wire [2:0]  opt_i,
  input  wire        dreqt1_i,
  input  wire        dreqt0_i,
  input  wire        dreq_i,
  input  wire        binv_i,
  input  wire [31:0] r_i,
  input  wire [31:0] s_i,
  input  wire [31:0] i_i,
  input  wire        slave_i,
  input  wire        oe_i,
  output wire        cda_o,
  output wire        cda_oe_o,
  output wire        drdy_o,
  output wire        drdy_oe_o,
  output wire        derr_o,
  output wire        derr_oe_o,
  output wire        excp_o,
  output wire        excp_oe_o,
  output wire        mserr_o,
  output wire [31:0] f_o,
  output wire        f_oe_o
`ifdef FORMAL
  ,
  output wire [63:0] f_R, f_S, f_RT, f_ST, f_F,
  output wire [31:0] f_I, f_IT, f_mode, f_prec,
  output wire [10:0] f_status,
  output wire [6:0] f_flags,
  output wire f_op_active, f_halted, f_save_active, f_read_valid,
  output wire [4:0] f_save_idx,
  output wire [2:0] f_read_opt,
  output wire [3:0] f_op_cycles
`endif
);

  amd_am29027 dut (
      .clk_i (clk_i),
      .reset_n_i (reset_n_i),
      .rw_i (rw_i),
      .opt_i (opt_i),
      .dreqt1_i (dreqt1_i),
      .dreqt0_i (dreqt0_i),
      .dreq_i (dreq_i),
      .binv_i (binv_i),
      .r_i (r_i),
      .s_i (s_i),
      .i_i (i_i),
      .f_o (f_o),
      .f_oe_o (f_oe_o),
      .cda_o (cda_o),
      .cda_oe_o (cda_oe_o),
      .drdy_o (drdy_o),
      .drdy_oe_o (drdy_oe_o),
      .derr_o (derr_o),
      .derr_oe_o (derr_oe_o),
      .excp_o (excp_o),
      .excp_oe_o (excp_oe_o),
      .mserr_o (mserr_o),
      .slave_i (slave_i),
      .oe_i (oe_i)
  );

`ifdef FORMAL
  // Re-export the DUT observation signals for the formal harness and
  // the debug driver (formal-only ports declared in the header).
  assign f_R = dut.o_R;
  assign f_S = dut.o_S;
  assign f_RT = dut.o_RT;
  assign f_ST = dut.o_ST;
  assign f_F = dut.o_F;
  assign f_I = dut.o_I;
  assign f_IT = dut.o_IT;
  assign f_mode = dut.o_mode;
  assign f_prec = dut.o_prec;
  assign f_status = dut.o_status;
  assign f_flags = dut.o_flags;
  assign f_op_active = dut.o_op_active;
  assign f_halted = dut.o_halted;
  assign f_save_active = dut.o_save_active;
  assign f_save_idx = dut.o_save_idx;
  assign f_read_valid = dut.o_read_valid;
  assign f_read_opt = dut.o_read_opt;
  assign f_op_cycles = dut.o_op_cycles;
`endif
endmodule
