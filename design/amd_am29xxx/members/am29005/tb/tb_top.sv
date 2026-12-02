// Testbench wrapper for AMD Am29005 exposing all 141 signal pins
// and read-only architectural observation taps for lockstep differential verification.

module tb_top (
  input  logic        clk,
  input  logic        rst_n,

  // Mode / Test / Control
  input  logic        test_n_i,
  input  logic [1:0]  cntl_i,

  // Three-bus data/address/instruction
  output logic [31:0] a_o,
  output logic        bus_oe_o,
  input  logic [31:0] d_in_i,
  output logic [31:0] d_out_o,
  output logic        d_oe_o,
  input  logic [31:0] i_i,

  // Instruction channel
  output logic        ireq_n_o,
  output logic        ireqt_o,
  output logic        pia_n_o,
  input  logic        irdy_n_i,
  input  logic        ierr_n_i,
  output logic        ibreq_n_o,
  input  logic        iback_n_i,

  // Data channel
  output logic        dreq_n_o,
  output logic [1:0]  dreqt_o,
  output logic [2:0]  opt_o,
  output logic        pda_n_o,
  output logic        rw_n_o,
  input  logic        drdy_n_i,
  input  logic        derr_n_i,
  input  logic        cda_n_i,
  input  logic        pen_n_i,
  output logic        dbreq_n_o,
  input  logic        dback_n_i,

  // Arbitration / Interlock
  input  logic        breq_n_i,
  output logic        bgrt_n_o,
  output logic        binv_n_o,
  output logic        lock_n_o,

  // MMU / Status
  output logic [1:0]  mpgm_o,
  output logic        sup_us_n_o,
  output logic [2:0]  stat_o,
  output logic        stat_oe_o,

  // Interrupts / Traps
  input  logic [3:0]  intr_n_i,
  input  logic [1:0]  trap_n_i,
  input  logic        warn_n_i,

  // Master / Slave compare
  input  logic        ms_chk_en_i,
  input  logic [31:0] ms_chk_a_i,
  output logic        mserr_n_o,

  // Read-only architectural observation taps (Verilator differential monitor)
  input  logic [7:0]  obs_gpr_idx_i,
  output logic [31:0] obs_gpr_val_o,
  output logic        obs_reset_done_o,
  output logic        obs_exec_will_pop_o,
  output logic        obs_vec_wait_o,
  output logic        obs_vec_done_o,
  output logic [31:0] obs_cur_pc_o,
  output logic [31:0] obs_pc1_o,
  output logic [31:0] obs_pc0_o,
  output logic [31:0] obs_pc2_o,
  output logic [15:0] obs_cps_o,
  output logic [15:0] obs_ops_o,
  output logic [5:0]  obs_cfg_o,
  output logic [11:0] obs_sr_o,
  output logic [31:0] obs_q_o,
  output logic [31:0] obs_sp_o,
  output logic [31:0] obs_cha_o,
  output logic [31:0] obs_chd_o,
  output logic [31:0] obs_chc_o,
  output logic [23:0] obs_tmc_o,
  output logic [26:0] obs_tmr_o,
  output logic [6:0]  obs_lru_o,
  output logic [9:0]  obs_mmuc_o,
  output logic [7:0]  obs_exop_o,
  output logic [7:0]  obs_ipc_o,
  output logic [7:0]  obs_ipa_o,
  output logic [7:0]  obs_ipb_o,
  output logic        obs_halted_o,
  output logic        obs_d_prim_v_o,
  output logic        obs_d_is_mult_o,
  output logic        obs_d_load_pending_o,
  output logic [7:0]  obs_d_load_pending_reg_o,
  output logic [7:0]  obs_prim_load_reg_o,
  output logic [7:0]  obs_pipe_load_reg_o,
  output logic        obs_btc_hit_o
);

  amd_am29005 u_dut (
    .clk         (clk),
    .rst_n       (rst_n),
    .test_n_i    (test_n_i),
    .cntl_i      (cntl_i),
    .a_o         (a_o),
    .bus_oe_o    (bus_oe_o),
    .d_in_i      (d_in_i),
    .d_out_o     (d_out_o),
    .d_oe_o      (d_oe_o),
    .i_i         (i_i),
    .ireq_n_o    (ireq_n_o),
    .ireqt_o     (ireqt_o),
    .pia_n_o     (pia_n_o),
    .irdy_n_i    (irdy_n_i),
    .ierr_n_i    (ierr_n_i),
    .ibreq_n_o   (ibreq_n_o),
    .iback_n_i   (iback_n_i),
    .dreq_n_o    (dreq_n_o),
    .dreqt_o     (dreqt_o),
    .opt_o       (opt_o),
    .pda_n_o     (pda_n_o),
    .rw_n_o      (rw_n_o),
    .drdy_n_i    (drdy_n_i),
    .derr_n_i    (derr_n_i),
    .cda_n_i     (cda_n_i),
    .pen_n_i     (pen_n_i),
    .dbreq_n_o   (dbreq_n_o),
    .dback_n_i   (dback_n_i),
    .breq_n_i    (breq_n_i),
    .bgrt_n_o    (bgrt_n_o),
    .binv_n_o    (binv_n_o),
    .lock_n_o    (lock_n_o),
    .mpgm_o      (mpgm_o),
    .sup_us_n_o  (sup_us_n_o),
    .stat_o      (stat_o),
    .stat_oe_o   (stat_oe_o),
    .intr_n_i    (intr_n_i),
    .trap_n_i    (trap_n_i),
    .warn_n_i    (warn_n_i),
    .ms_chk_en_i (ms_chk_en_i),
    .ms_chk_a_i  (ms_chk_a_i),
    .mserr_n_o   (mserr_n_o)
  );

  /* verilator lint_off HIERPARAM */
  always_comb begin
    if (obs_gpr_idx_i == 8'd1) begin
      obs_gpr_val_o = u_dut.u_core.sp_q;
    end else if (obs_gpr_idx_i >= 8'd64 && obs_gpr_idx_i <= 8'd127) begin
      obs_gpr_val_o = u_dut.u_core.gpr_global_q[obs_gpr_idx_i[5:0]];
    end else if (obs_gpr_idx_i >= 8'd128) begin
      obs_gpr_val_o = u_dut.u_core.gpr_local_q[obs_gpr_idx_i[6:0]];
    end else begin
      obs_gpr_val_o = 32'd0;
    end
  end
  /* verilator lint_on HIERPARAM */

  assign obs_reset_done_o         = u_dut.u_core.reset_exit_done_q;
  assign obs_exec_will_pop_o      = u_dut.u_core.exec_will_pop;
  assign obs_vec_wait_o           = u_dut.u_core.vec_fetch_wait_q;
  assign obs_vec_done_o           = u_dut.u_core.d_prim_v_q && u_dut.u_core.d_prim_is_vec_q && u_dut.u_core.d_prim_done;
  assign obs_cur_pc_o             = u_dut.u_core.cur_pc;
  assign obs_pc1_o                = u_dut.u_core.pc1_q;
  assign obs_pc0_o                = u_dut.u_core.pc0_q;
  assign obs_pc2_o                = u_dut.u_core.pc2_q;
  assign obs_cps_o                = u_dut.u_core.cps_q;
  assign obs_ops_o                = u_dut.u_core.ops_q;
  assign obs_cfg_o                = u_dut.u_core.cfg_q;
  assign obs_sr_o                 = u_dut.u_core.sr_q;
  assign obs_q_o                  = u_dut.u_core.q_q;
  assign obs_sp_o                 = u_dut.u_core.sp_q;
  assign obs_cha_o                = u_dut.u_core.cha_q;
  assign obs_chd_o                = u_dut.u_core.chd_q;
  assign obs_chc_o                = u_dut.u_core.chc_q;
  assign obs_tmc_o                = u_dut.u_core.tmc_q;
  assign obs_tmr_o                = u_dut.u_core.tmr_q;
  assign obs_lru_o                = u_dut.u_core.lru_q;
  assign obs_mmuc_o               = u_dut.u_core.mmuc_q;
  assign obs_exop_o               = u_dut.u_core.exop_q;
  assign obs_ipc_o                = u_dut.u_core.ipc_q;
  assign obs_ipa_o                = u_dut.u_core.ipa_q;
  assign obs_ipb_o                = u_dut.u_core.ipb_q;
  assign obs_halted_o             = u_dut.u_core.halted_q;
  assign obs_d_prim_v_o           = u_dut.u_core.d_prim_v_q;
  assign obs_d_is_mult_o          = u_dut.u_core.d_prim_v_q && u_dut.u_core.d_prim_is_mult_q;
  assign obs_d_load_pending_o     = u_dut.u_core.prim_load_pend || u_dut.u_core.pipe_load_pend;
  assign obs_d_load_pending_reg_o = u_dut.u_core.prim_load_pend ? u_dut.u_core.d_prim_reg_q : u_dut.u_core.d_pipe_reg_q;
  assign obs_prim_load_reg_o      = (u_dut.u_core.d_prim_v_q && u_dut.u_core.d_prim_is_load_q) ? u_dut.u_core.d_prim_reg_q : 8'd0;
  assign obs_pipe_load_reg_o      = (u_dut.u_core.d_pipe_v_q && u_dut.u_core.d_pipe_is_load_q) ? u_dut.u_core.d_pipe_reg_q : 8'd0;
  assign obs_btc_hit_o            = u_dut.u_core.branch_btc_hit;

endmodule
