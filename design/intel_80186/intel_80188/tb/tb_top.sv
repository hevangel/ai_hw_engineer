`timescale 1ns / 1ps
module tb_top;
  import uvm_pkg::*;
  import intel_80188_uvm_pkg::*;

  logic x1 = 1'b0;
  always #5 x1 = ~x1;

  intel_80188_if vif (.x1_i(x1));

  intel_80188_chip dut (
    .x1_i          (x1),
    .res_n_i       (vif.res_n_i),
    .ardy_i        (vif.ardy_i),
    .srdy_i        (vif.srdy_i),
    .rd_qsmd_n_i   (vif.rd_qsmd_n_i),
    .hold_i        (vif.hold_i),
    .nmi_i         (vif.nmi_i),
    .int_i         (vif.int_i),
    .test_n_i      (vif.test_n_i),
    .drq_i         (vif.drq_i),
    .tmr_in_i      (vif.tmr_in_i),
    .ad_i          (vif.ad_i),
    .clkout_o      (vif.clkout_o),
    .reset_o       (vif.reset_o),
    .ad_o          (vif.ad_o),
    .ad_oe_o       (vif.ad_oe_o),
    .a_high_o      (vif.a_high_o),
    .a_high_oe_o   (vif.a_high_oe_o),
    .a_s_o         (vif.a_s_o),
    .a_s_oe_o      (vif.a_s_oe_o),
    .s7_o          (vif.s7_o),
    .s7_oe_o       (vif.s7_oe_o),
    .s_n_o         (vif.s_n_o),
    .s_oe_o        (vif.s_oe_o),
    .ale_qs0_o     (vif.ale_qs0_o),
    .rd_n_o        (vif.rd_n_o),
    .rd_oe_o       (vif.rd_oe_o),
    .wr_qs1_n_o    (vif.wr_qs1_n_o),
    .wr_oe_o       (vif.wr_oe_o),
    .den_n_o       (vif.den_n_o),
    .den_oe_o      (vif.den_oe_o),
    .dt_r_o        (vif.dt_r_o),
    .dt_r_oe_o     (vif.dt_r_oe_o),
    .lock_n_o      (vif.lock_n_o),
    .lock_oe_o     (vif.lock_oe_o),
    .hlda_o        (vif.hlda_o),
    .inta_n_o      (vif.inta_n_o),
    .inta_oe_o     (vif.inta_oe_o),
    .irmx_irq_o    (vif.irmx_irq_o),
    .irmx_irq_oe_o (vif.irmx_irq_oe_o),
    .irmx_vec_o    (vif.irmx_vec_o),
    .irmx_vec_oe_o (vif.irmx_vec_oe_o),
    .tmr_out_o     (vif.tmr_out_o),
    .ucs_n_o       (vif.ucs_n_o),
    .lcs_n_o       (vif.lcs_n_o),
    .mcs_n_o       (vif.mcs_n_o),
    .pcs_n_o       (vif.pcs_n_o),
    .pcs5_a1_o     (vif.pcs5_a1_o),
    .pcs6_a2_o     (vif.pcs6_a2_o),
    .phase_o       (vif.phase_o),
    .queue_count_o (vif.queue_count_o),
    .regs_o        (vif.regs_o),
    .segs_o        (vif.segs_o),
    .ip_o          (vif.ip_o),
    .flags_o       (vif.flags_o),
    .relreg_o      (vif.relreg_o),
    .retire_o      (vif.retire_o),
    .halted_o      (vif.halted_o),
    .fault_o       (vif.fault_o),
    .esc_valid_o   (vif.esc_valid_o)
  );

  initial begin
    uvm_config_db#(virtual intel_80188_if)::set(null, "*", "vif", vif);
    run_test("intel_80188_test");
  end
endmodule
