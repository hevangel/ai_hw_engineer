`timescale 1ns / 1ps
// Intel 80188 Top-Level High-Integration 8-Bit-Bus Microprocessor.
// Instantiates the shared 80186 EU and peripherals from ../../intel_80186/src/
// with DMA configured BUS_16BIT=0 behind the native 8-bit intel_80188_biu.
module intel_80188_chip (
    input  logic        x1_i,
    input  logic        res_n_i,
    input  logic        ardy_i,
    input  logic        srdy_i,
    input  logic        rd_qsmd_n_i,
    input  logic        hold_i,
    input  logic        nmi_i,
    input  logic [3:0]  int_i,
    input  logic        test_n_i,
    input  logic [1:0]  drq_i,
    input  logic [1:0]  tmr_in_i,
    input  logic [7:0]  ad_i,
    // Clocks & Reset outputs
    output logic        clkout_o,
    output logic        reset_o,
    // 8-bit Multiplexed Address/Data, Address-Only A15:8 & Control
    output logic [7:0]  ad_o,
    output logic        ad_oe_o,
    output logic [7:0]  a_high_o,
    output logic        a_high_oe_o,
    output logic [3:0]  a_s_o,
    output logic        a_s_oe_o,
    output logic        s7_o,
    output logic        s7_oe_o,
    output logic [2:0]  s_n_o,
    output logic        s_oe_o,
    output logic        ale_qs0_o,
    output logic        rd_n_o,
    output logic        rd_oe_o,
    output logic        wr_qs1_n_o,
    output logic        wr_oe_o,
    output logic        den_n_o,
    output logic        den_oe_o,
    output logic        dt_r_o,
    output logic        dt_r_oe_o,
    output logic        lock_n_o,
    output logic        lock_oe_o,
    output logic        hlda_o,
    // Interrupt / Timer / Chip-Select outputs
    output logic [1:0]  inta_n_o,
    output logic [1:0]  inta_oe_o,
    output logic        irmx_irq_o,
    output logic        irmx_irq_oe_o,
    output logic [7:0]  irmx_vec_o,
    output logic        irmx_vec_oe_o,
    output logic [1:0]  tmr_out_o,
    output logic        ucs_n_o,
    output logic        lcs_n_o,
    output logic [3:0]  mcs_n_o,
    output logic [4:0]  pcs_n_o,
    output logic        pcs5_a1_o,
    output logic        pcs6_a2_o,
    // Verification observability
    output logic [2:0]  phase_o,
    output logic [2:0]  queue_count_o,
    output logic [127:0] regs_o,
    output logic [63:0] segs_o,
    output logic [15:0] ip_o,
    output logic [15:0] flags_o,
    output logic [15:0] relreg_o,
    output logic        retire_o,
    output logic        halted_o,
    output logic        fault_o,
    output logic        esc_valid_o
);
  logic clk_en, rst_n, ext_ready, qsmd;

  logic        eu_req, eu_write, eu_fetch, eu_first, eu_io, eu_intack, eu_ready;
  logic [19:0] eu_addr;
  logic [1:0]  eu_be;
  logic [15:0] eu_wdata, eu_rdata;
  logic        flush, suspend, inhibit, lock, intack_pulse, nmi_ack;

  logic        dma_req, dma_write, dma_io, dma_ack;
  logic [19:0] dma_addr;
  logic [1:0]  dma_be;
  logic [15:0] dma_wdata, dma_rdata;
  logic [1:0]  dma_irq_pulse;
  logic [2:0]  tmr_irq_pulse;
  logic        t2_mc_pulse;

  logic        pic_intr, pic_cascade, pic_cascade_sel, dhlth;
  logic [7:0]  pic_vec;

  logic [19:0] dec_addr;
  logic        dec_io, dec_is_dma, pcb_hit, pcb_rd_pulse, pcb_wr;
  logic [6:0]  pcb_word_addr;
  logic [15:0] pcb_wdata, pcb_rdata, relreg;
  logic [1:0]  pcb_be;

  logic        cs_ready, cs_bus_active, cs_latch_t1, cs_ready_sample, cs_bus_intack;

  logic [15:0] intvec_w, poll_w, pollsts_w, imask_w, primsk_w, inserv_w, reqst_w, intsts_w;
  logic [15:0] tcucon_w, dma0con_w, dma1con_w, i0con_w, i1con_w, i2con_w, i3con_w;
  logic [15:0] t0_cnt_w, t0_cmpa_w, t0_cmpb_w, t0_con_w;
  logic [15:0] t1_cnt_w, t1_cmpa_w, t1_cmpb_w, t1_con_w;
  logic [15:0] t2_cnt_w, t2_cmpa_w, t2_con_w;
  logic [15:0] umcs_w, lmcs_w, pacs_w, mmcs_w, mpcs_w;
  logic [15:0] d0_srcl_w, d0_srch_w, d0_dstl_w, d0_dsth_w, d0_tc_w, d0_con_w;
  logic [15:0] d1_srcl_w, d1_srch_w, d1_dstl_w, d1_dsth_w, d1_tc_w, d1_con_w;
  logic [5:0]  unused_esc_opcode;
  logic [19:0] unused_esc_addr;

  assign relreg_o = relreg;

  intel_80186_clkgen clkgen (
      .x1_i       (x1_i),
      .res_n_i    (res_n_i),
      .ardy_i     (ardy_i),
      .srdy_i     (srdy_i),
      .rd_qsmd_n_i(rd_qsmd_n_i),
      .clkout_o   (clkout_o),
      .clk_en_o   (clk_en),
      .rst_n_o    (rst_n),
      .reset_o    (reset_o),
      .ext_ready_o(ext_ready),
      .qsmd_o     (qsmd)
  );

  intel_80186_eu eu (
      .clk                   (x1_i),
      .clk_en                (clk_en),
      .rst_n                 (rst_n),
      .bus_ready_i           (eu_ready),
      .bus_rdata_i           (eu_rdata),
      .bus_req_o             (eu_req),
      .bus_write_o           (eu_write),
      .bus_fetch_o           (eu_fetch),
      .bus_first_o           (eu_first),
      .bus_io_o              (eu_io),
      .bus_intack_o          (eu_intack),
      .bus_addr_o            (eu_addr),
      .bus_be_o              (eu_be),
      .bus_wdata_o           (eu_wdata),
      .intr_i                (pic_intr),
      .intr_vec_i            (pic_vec),
      .intr_cascade_i        (pic_cascade),
      .nmi_i                 (nmi_i),
      .hlda_i                (hlda_o),
      .test_n_i              (test_n_i),
      .relreg_et_i           (relreg[15]),
      .intack_pulse_o        (intack_pulse),
      .nmi_ack_o             (nmi_ack),
      .halted_o              (halted_o),
      .fault_o               (fault_o),
      .retire_o              (retire_o),
      .lock_o                (lock),
      .redirect_o            (flush),
      .prefetch_suspend_o    (suspend),
      .arbitration_inhibit_o (inhibit),
      .esc_valid_o           (esc_valid_o),
      .esc_opcode_o          (unused_esc_opcode),
      .esc_address_o         (unused_esc_addr),
      .regs_o                (regs_o),
      .segs_o                (segs_o),
      .ip_o                  (ip_o),
      .flags_o               (flags_o)
  );

  intel_80188_biu biu (
      .clk              (x1_i),
      .clk_en           (clk_en),
      .clkout_i         (clkout_o),
      .rst_n            (rst_n),
      .qsmd_i           (qsmd),
      .ext_ready_i      (ext_ready),
      .ad_i             (ad_i),
      .hold_i           (hold_i),
      .eu_req_i         (eu_req),
      .eu_write_i       (eu_write),
      .eu_fetch_i       (eu_fetch),
      .eu_first_i       (eu_first),
      .eu_io_i          (eu_io),
      .eu_intack_i      (eu_intack),
      .eu_addr_i        (eu_addr),
      .eu_be_i          (eu_be),
      .eu_wdata_i       (eu_wdata),
      .flush_i          (flush),
      .suspend_i        (suspend),
      .inhibit_i        (inhibit),
      .lock_i           (lock),
      .halted_i         (halted_o),
      .cs_i             (segs_o[31:16]),
      .ip_i             (ip_o),
      .eu_ready_o       (eu_ready),
      .eu_rdata_o       (eu_rdata),
      .dma_req_i        (dma_req),
      .dma_write_i      (dma_write),
      .dma_io_i         (dma_io),
      .dma_addr_i       (dma_addr),
      .dma_be_i         (dma_be),
      .dma_wdata_i      (dma_wdata),
      .dma_ack_o        (dma_ack),
      .dma_rdata_o      (dma_rdata),
      .pcb_hit_i        (pcb_hit),
      .pcb_rdata_i      (pcb_rdata),
      .cs_ready_i       (cs_ready),
      .dec_addr_o       (dec_addr),
      .dec_io_o         (dec_io),
      .dec_is_dma_o     (dec_is_dma),
      .cs_bus_active_o  (cs_bus_active),
      .cs_latch_t1_o    (cs_latch_t1),
      .cs_ready_sample_o(cs_ready_sample),
      .cs_bus_intack_o  (cs_bus_intack),
      .pcb_rd_pulse_o   (pcb_rd_pulse),
      .pcb_wr_o         (pcb_wr),
      .pcb_word_addr_o  (pcb_word_addr),
      .pcb_wdata_o      (pcb_wdata),
      .pcb_be_o         (pcb_be),
      .slave_mode_i     (relreg[14]),
      .cascade_sel_i    (pic_cascade_sel),
      .ad_o             (ad_o),
      .ad_oe_o          (ad_oe_o),
      .a_high_o         (a_high_o),
      .a_high_oe_o      (a_high_oe_o),
      .a_s_o            (a_s_o),
      .a_s_oe_o         (a_s_oe_o),
      .s7_o             (s7_o),
      .s7_oe_o          (s7_oe_o),
      .s_n_o            (s_n_o),
      .s_oe_o           (s_oe_o),
      .ale_qs0_o        (ale_qs0_o),
      .rd_n_o           (rd_n_o),
      .rd_oe_o          (rd_oe_o),
      .wr_qs1_n_o       (wr_qs1_n_o),
      .wr_oe_o          (wr_oe_o),
      .den_n_o          (den_n_o),
      .den_oe_o         (den_oe_o),
      .dt_r_o           (dt_r_o),
      .dt_r_oe_o        (dt_r_oe_o),
      .lock_n_o         (lock_n_o),
      .lock_oe_o        (lock_oe_o),
      .hlda_o           (hlda_o),
      .inta_n_o         (inta_n_o),
      .inta_oe_o        (inta_oe_o),
      .phase_o          (phase_o),
      .queue_count_o    (queue_count_o)
  );

  intel_80186_pcb pcb (
      .clk            (x1_i),
      .clk_en         (clk_en),
      .rst_n          (rst_n),
      .addr_i         (dec_addr),
      .addr_io_i      (dec_io),
      .is_dma_i       (dec_is_dma),
      .pcb_hit_o      (pcb_hit),
      .pcb_rd_pulse_i (pcb_rd_pulse),
      .pcb_wr_i       (pcb_wr),
      .pcb_word_addr_i(pcb_word_addr),
      .pcb_wdata_i    (pcb_wdata),
      .pcb_be_i       (pcb_be),
      .pcb_rdata_o    (pcb_rdata),
      .relreg_o       (relreg),
      .intvec_i       (intvec_w),
      .poll_i         (poll_w),
      .pollsts_i      (pollsts_w),
      .imask_i        (imask_w),
      .primsk_i       (primsk_w),
      .inserv_i       (inserv_w),
      .reqst_i        (reqst_w),
      .intsts_i       (intsts_w),
      .tcucon_i       (tcucon_w),
      .dma0con_i      (dma0con_w),
      .dma1con_i      (dma1con_w),
      .i0con_i        (i0con_w),
      .i1con_i        (i1con_w),
      .i2con_i        (i2con_w),
      .i3con_i        (i3con_w),
      .t0_cnt_i       (t0_cnt_w),   .t0_cmpa_i(t0_cmpa_w), .t0_cmpb_i(t0_cmpb_w), .t0_con_i(t0_con_w),
      .t1_cnt_i       (t1_cnt_w),   .t1_cmpa_i(t1_cmpa_w), .t1_cmpb_i(t1_cmpb_w), .t1_con_i(t1_con_w),
      .t2_cnt_i       (t2_cnt_w),   .t2_cmpa_i(t2_cmpa_w), .t2_con_i(t2_con_w),
      .umcs_i         (umcs_w),     .lmcs_i(lmcs_w), .pacs_i(pacs_w), .mmcs_i(mmcs_w), .mpcs_i(mpcs_w),
      .d0_srcl_i      (d0_srcl_w),  .d0_srch_i(d0_srch_w), .d0_dstl_i(d0_dstl_w), .d0_dsth_i(d0_dsth_w), .d0_tc_i(d0_tc_w), .d0_con_i(d0_con_w),
      .d1_srcl_i      (d1_srcl_w),  .d1_srch_i(d1_srch_w), .d1_dstl_i(d1_dstl_w), .d1_dsth_i(d1_dsth_w), .d1_tc_i(d1_tc_w), .d1_con_i(d1_con_w)
  );

  intel_80186_cs cs_unit (
      .clk               (x1_i),
      .clk_en            (clk_en),
      .rst_n             (rst_n),
      .pcb_wr_i          (pcb_wr),
      .pcb_word_addr_i   (pcb_word_addr),
      .pcb_wdata_i       (pcb_wdata),
      .pcb_be_i          (pcb_be),
      .umcs_o            (umcs_w),
      .lmcs_o            (lmcs_w),
      .pacs_o            (pacs_w),
      .mmcs_o            (mmcs_w),
      .mpcs_o            (mpcs_w),
      .bus_active_i      (cs_bus_active),
      .bus_latch_t1_i    (cs_latch_t1),
      .bus_ready_sample_i(cs_ready_sample),
      .bus_addr_i        (dec_addr),
      .bus_io_i          (dec_io),
      .bus_intack_i      (cs_bus_intack),
      .ext_ready_i       (ext_ready),
      .cs_ready_o        (cs_ready),
      .ucs_n_o           (ucs_n_o),
      .lcs_n_o           (lcs_n_o),
      .mcs_n_o           (mcs_n_o),
      .pcs_n_o           (pcs_n_o),
      .pcs5_a1_o         (pcs5_a1_o),
      .pcs6_a2_o         (pcs6_a2_o)
  );

  intel_80186_timers timers (
      .clk             (x1_i),
      .clk_en          (clk_en),
      .rst_n           (rst_n),
      .pcb_wr_i        (pcb_wr),
      .pcb_word_addr_i (pcb_word_addr),
      .pcb_wdata_i     (pcb_wdata),
      .pcb_be_i        (pcb_be),
      .tmr_in_i        (tmr_in_i),
      .tmr_out_o       (tmr_out_o),
      .tmr_irq_pulse_o (tmr_irq_pulse),
      .t2_mc_pulse_o   (t2_mc_pulse),
      .t0_cnt_o        (t0_cnt_w), .t0_cmpa_o(t0_cmpa_w), .t0_cmpb_o(t0_cmpb_w), .t0_con_o(t0_con_w),
      .t1_cnt_o        (t1_cnt_w), .t1_cmpa_o(t1_cmpa_w), .t1_cmpb_o(t1_cmpb_w), .t1_con_o(t1_con_w),
      .t2_cnt_o        (t2_cnt_w), .t2_cmpa_o(t2_cmpa_w), .t2_con_o(t2_con_w)
  );

  // Intel 80188 DMA executes byte-only transfers regardless of DxCON.B/W.
  intel_80186_dma #(.BUS_16BIT(1'b0)) dma (
      .clk            (x1_i),
      .clk_en         (clk_en),
      .rst_n          (rst_n),
      .pcb_wr_i       (pcb_wr),
      .pcb_word_addr_i(pcb_word_addr),
      .pcb_wdata_i    (pcb_wdata),
      .pcb_be_i       (pcb_be),
      .d0_srcl_o      (d0_srcl_w), .d0_srch_o(d0_srch_w), .d0_dstl_o(d0_dstl_w), .d0_dsth_o(d0_dsth_w), .d0_tc_o(d0_tc_w), .d0_con_o(d0_con_w),
      .d1_srcl_o      (d1_srcl_w), .d1_srch_o(d1_srch_w), .d1_dstl_o(d1_dstl_w), .d1_dsth_o(d1_dsth_w), .d1_tc_o(d1_tc_w), .d1_con_o(d1_con_w),
      .drq_i          (drq_i),
      .t2_mc_pulse_i  (t2_mc_pulse),
      .dhlth_i        (dhlth),
      .dma_irq_pulse_o(dma_irq_pulse),
      .dma_req_o      (dma_req),
      .dma_write_o    (dma_write),
      .dma_io_o       (dma_io),
      .dma_addr_o     (dma_addr),
      .dma_be_o       (dma_be),
      .dma_wdata_o    (dma_wdata),
      .dma_ack_i      (dma_ack),
      .dma_rdata_i    (dma_rdata)
  );

  intel_80186_pic pic (
      .clk               (x1_i),
      .clk_en            (clk_en),
      .rst_n             (rst_n),
      .slave_mode_i      (relreg[14]),
      .pcb_rd_pulse_i    (pcb_rd_pulse),
      .pcb_wr_i          (pcb_wr),
      .pcb_word_addr_i   (pcb_word_addr),
      .pcb_wdata_i       (pcb_wdata),
      .pcb_be_i          (pcb_be),
      .intvec_o          (intvec_w),
      .poll_o            (poll_w),
      .pollsts_o         (pollsts_w),
      .imask_o           (imask_w),
      .primsk_o          (primsk_w),
      .inserv_o          (inserv_w),
      .reqst_o           (reqst_w),
      .intsts_o          (intsts_w),
      .tcucon_o          (tcucon_w),
      .dma0con_o         (dma0con_w),
      .dma1con_o         (dma1con_w),
      .i0con_o           (i0con_w),
      .i1con_o           (i1con_w),
      .i2con_o           (i2con_w),
      .i3con_o           (i3con_w),
      .tmr_irq_pulse_i   (tmr_irq_pulse),
      .dma_irq_pulse_i   (dma_irq_pulse),
      .int_i             (int_i),
      .nmi_ack_i         (nmi_ack),
      .cpu_intack_pulse_i(intack_pulse),
      .cpu_intr_o        (pic_intr),
      .cpu_vec_o         (pic_vec),
      .cpu_cascade_o     (pic_cascade),
      .cpu_cascade_sel_o (pic_cascade_sel),
      .dhlth_o           (dhlth),
      .irmx_irq_o        (irmx_irq_o),
      .irmx_irq_oe_o     (irmx_irq_oe_o),
      .irmx_vec_o        (irmx_vec_o),
      .irmx_vec_oe_o     (irmx_vec_oe_o)
  );
endmodule
