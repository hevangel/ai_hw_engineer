// AMD Am29005 Low-Cost Streamlined Instruction Processor — Top-Level RTL
//
// Primary contract: Am29000 and Am29005 Streamlined Instruction Microprocessors
// Data Sheet, Publication # 09075 Rev. E Amendment /0 (February 1993),
// cross-checked with Evaluating and Programming the 29K RISC Family (1995).
//
// Architectural delta vs Am29000:
//   - Pin-compatible 168-PQFP (141 signal pins); 16 MHz speed grade (9 MIPS).
//   - No on-chip 64-entry MMU/TLB (HAS_MMU = 0): physical addressing only;
//     MPGM[1:0] are always driven Low (2'b00) on accesses (09075 Rev. E).
//   - No on-chip 512-byte Branch Target Cache (HAS_BTC = 0): all taken
//     branches fetch directly from the instruction channel.
//   - ASSUMPTION-01..06 inherited from amd_am29000.sv.
//   - ASSUMPTION-07: Supervisor MTTLB acts as a no-op and Supervisor MFTLB
//     returns 32'd0 (User mode still traps Vector 9 Protection Violation).
//     INV is a no-op; IRETINV behaves identically to IRET.

module amd_am29005 (
  input  logic        clk,
  input  logic        rst_n,

  input  logic        test_n_i,
  input  logic [1:0]  cntl_i,

  output logic [31:0] a_o,
  output logic        bus_oe_o,
  input  logic [31:0] d_in_i,
  output logic [31:0] d_out_o,
  output logic        d_oe_o,
  input  logic [31:0] i_i,

  output logic        ireq_n_o,
  output logic        ireqt_o,
  output logic        pia_n_o,
  input  logic        irdy_n_i,
  input  logic        ierr_n_i,
  output logic        ibreq_n_o,
  input  logic        iback_n_i,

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
  output logic        mserr_n_o
);

  amd_am29000 #(
    .HAS_MMU     (1'b0),
    .HAS_BTC     (1'b0),
    .CFG_PRL_VAL (8'h00)
  ) u_core (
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
    .mserr_n_o   (mserr_n_o),
    .cfg_cd_o    (),
    .inv_all_o   ()
  );

`ifdef FORMAL
  `include "amd_am29005_props.sv"
`endif

endmodule
