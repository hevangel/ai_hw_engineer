// Testbench wrapper for amd_am29035
module tb_top (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        test_n_i,
  input  logic [1:0]  cntl_i,
  output logic [31:0] a_o,
  output logic        bus_oe_o,
  input  logic [31:0] id_in_i,
  output logic [31:0] id_out_o,
  output logic        id_oe_o,
  output logic        req_n_o,
  output logic        is_inst_o,
  output logic        ireqt_o,
  output logic [1:0]  dreqt_o,
  output logic [2:0]  opt_o,
  output logic        rw_n_o,
  input  logic        rdy_n_i,
  input  logic        err_n_i,
  input  logic        cda_n_i,
  output logic        burst_req_n_o,
  input  logic        burst_ack_n_i,
  input  logic [1:0]  bus_width_i,
  input  logic        breq_n_i,
  output logic        bgrt_n_o,
  output logic        binv_n_o,
  output logic        lock_n_o,
  output logic [1:0]  mpgm_o,
  output logic        sup_us_n_o,
  output logic [2:0]  stat_o,
  output logic        stat_oe_o,
  input  logic [3:0]  intr_n_i,
  input  logic [1:0]  trap_n_i,
  input  logic        warn_n_i,
  input  logic        ms_chk_en_i,
  input  logic [31:0] ms_chk_a_i,
  output logic        mserr_n_o,
  input  logic        tck_i,
  input  logic        trst_n_i,
  input  logic        tms_i,
  input  logic        tdi_i,
  output logic        tdo_o,
  output logic        tdo_oe_o,
  output logic        icache_hit_o,

  // Read-only architectural observation taps
  input  logic [7:0]  obs_gpr_idx_i,
  output logic [31:0] obs_gpr_val_o,
  output logic        obs_exec_will_pop_o,
  output logic [31:0] obs_cur_pc_o,
  output logic [31:0] obs_pc1_o,
  output logic [31:0] obs_pc0_o,
  output logic [15:0] obs_cps_o,
  output logic [5:0]  obs_cfg_o,
  output logic [11:0] obs_sr_o,
  output logic [31:0] obs_q_o,
  output logic [31:0] obs_sp_o,
  output logic        obs_halted_o,
  output logic        obs_d_load_pending_o,
  output logic [7:0]  obs_d_load_pending_reg_o
);

  amd_am29035 u_dut (
    .clk           (clk),
    .rst_n         (rst_n),
    .test_n_i      (test_n_i),
    .cntl_i        (cntl_i),
    .a_o           (a_o),
    .bus_oe_o      (bus_oe_o),
    .id_in_i       (id_in_i),
    .id_out_o      (id_out_o),
    .id_oe_o       (id_oe_o),
    .req_n_o       (req_n_o),
    .is_inst_o     (is_inst_o),
    .ireqt_o       (ireqt_o),
    .dreqt_o       (dreqt_o),
    .opt_o         (opt_o),
    .rw_n_o        (rw_n_o),
    .rdy_n_i       (rdy_n_i),
    .err_n_i       (err_n_i),
    .cda_n_i       (cda_n_i),
    .burst_req_n_o (burst_req_n_o),
    .burst_ack_n_i (burst_ack_n_i),
    .bus_width_i   (bus_width_i),
    .breq_n_i      (breq_n_i),
    .bgrt_n_o      (bgrt_n_o),
    .binv_n_o      (binv_n_o),
    .lock_n_o      (lock_n_o),
    .mpgm_o        (mpgm_o),
    .sup_us_n_o    (sup_us_n_o),
    .stat_o        (stat_o),
    .stat_oe_o     (stat_oe_o),
    .intr_n_i      (intr_n_i),
    .trap_n_i      (trap_n_i),
    .warn_n_i      (warn_n_i),
    .ms_chk_en_i   (ms_chk_en_i),
    .ms_chk_a_i    (ms_chk_a_i),
    .mserr_n_o     (mserr_n_o),
    .tck_i         (tck_i),
    .trst_n_i      (trst_n_i),
    .tms_i         (tms_i),
    .tdi_i         (tdi_i),
    .tdo_o         (tdo_o),
    .tdo_oe_o      (tdo_oe_o),
    .icache_hit_o  (icache_hit_o)
  );

  /* verilator lint_off HIERPARAM */
  always_comb begin
    if (obs_gpr_idx_i == 8'd1) obs_gpr_val_o = u_dut.u_035.u_core.sp_q;
    else if (obs_gpr_idx_i >= 8'd64 && obs_gpr_idx_i <= 8'd127) obs_gpr_val_o = u_dut.u_035.u_core.gpr_global_q[obs_gpr_idx_i[5:0]];
    else if (obs_gpr_idx_i >= 8'd128) obs_gpr_val_o = u_dut.u_035.u_core.gpr_local_q[obs_gpr_idx_i[6:0]];
    else obs_gpr_val_o = 32'd0;
  end
  /* verilator lint_on HIERPARAM */

  assign obs_exec_will_pop_o      = u_dut.u_035.u_core.exec_will_pop;
  assign obs_cur_pc_o             = u_dut.u_035.u_core.cur_pc;
  assign obs_pc1_o                = u_dut.u_035.u_core.pc1_q;
  assign obs_pc0_o                = u_dut.u_035.u_core.pc0_q;
  assign obs_cps_o                = u_dut.u_035.u_core.cps_q;
  assign obs_cfg_o                = u_dut.u_035.u_core.cfg_q;
  assign obs_sr_o                 = u_dut.u_035.u_core.sr_q;
  assign obs_q_o                  = u_dut.u_035.u_core.q_q;
  assign obs_sp_o                 = u_dut.u_035.u_core.sp_q;
  assign obs_halted_o             = u_dut.u_035.u_core.halted_q;
  assign obs_d_load_pending_o     = u_dut.u_035.u_core.prim_load_pend || u_dut.u_035.u_core.pipe_load_pend;
  assign obs_d_load_pending_reg_o = u_dut.u_035.u_core.prim_load_pend ? u_dut.u_035.u_core.d_prim_reg_q : u_dut.u_035.u_core.d_pipe_reg_q;

endmodule
