// AMD Am29000 Streamlined Instruction Processor — Top-Level RTL
//
// Primary contract: Am29000 Data Sheet, Publication # 09075 Rev. C
// Amendment 0 (November 1989), 1990 29K Family Data Book pp. 1-3..1-111,
// cross-checked with the 1987 Am29000 User's Manual.
//
// Pin-faithful digital interface (141 signal pins with pad-split for
// bidirectional D[31:0] and three-state outputs under TEST_n / BGRT_n):
//   ASSUMPTION-01: GPRs, unreset SPRs, TLB, BTC cleared on !rst_n.
//   ASSUMPTION-02: Single synchronous rising-edge clk; rst_n = active-low RESET.
//   ASSUMPTION-03: Pad split (d_in_i / d_out_o / d_oe_o, bus_oe_o, stat_oe_o).
//   ASSUMPTION-04: CFG.PRL = 8'h00 (1987 UM p. 3-13).
//   ASSUMPTION-05: Synchronous channel sampling on rising clk.
//   ASSUMPTION-06: MSERR_n compares internal address output vs ms_chk_a_i when ms_chk_en_i=1.

/* verilator lint_off IMPORTSTAR */
import amd_am29000_pkg::*;
/* verilator lint_on IMPORTSTAR */

module amd_am29050 #(
  parameter bit         HAS_MMU     = 1'b1,
  parameter bit         HAS_BTC     = 1'b1,
  parameter logic [7:0] CFG_PRL_VAL = 8'h20
) (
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

  // Master / Slave compare (never 3-stated)
  input  logic        ms_chk_en_i,
  input  logic [31:0] ms_chk_a_i,
  output logic        mserr_n_o
);

  // -------------------------------------------------------------------------
  // Architected State
  // -------------------------------------------------------------------------
  logic [31:0] sp_q;
  logic [31:0] gpr_global_q [0:63];
  logic [31:0] gpr_local_q  [0:127];

  logic [31:0] vab_q;
  logic [15:0] ops_q;
  logic [15:0] cps_q;
  logic [5:0]  cfg_q;       // {DW, VF, RV, BO, CP, CD}
  logic        cfg_cd_act_q;
  logic [31:0] cha_q;
  logic [31:0] chd_q;
  logic [31:0] chc_q;
  logic [15:0] rbp_q;
  logic [23:0] tmc_q;
  logic [26:0] tmr_q;       // {OV, IN, IE, TRV[23:0]}
  logic [31:0] spr_pc0_q;
  logic [31:0] spr_pc1_q;
  logic [31:0] spr_pc2_q;
  logic [9:0]  mmuc_q;      // {PS[1:0], PID[7:0]}
  logic [1:0]  mmuc_ps_pend_q;
  logic        mmuc_ps_pend_v_q;
  logic [6:0]  lru_q;

  logic [7:0]  ipc_q, ipa_q, ipb_q;
  logic [31:0] q_q;
  logic [11:0] sr_q;        // {DF, V, N, Z, C, BP[1:0], FC[4:0]}
  logic [8:0]  fpe_q;
  logic [1:0]  inte_q;
  logic [13:0] fps_q;
  logic [7:0]  exop_q;

  // Execution pipeline & mode state
  logic [31:0] pc0_q;
  logic [31:0] pc1_q;
  logic [31:0] pc2_q;
  logic [2:0]  stat_q;
  logic        halted_q;
  logic        halted_from_rst_q;
  logic        step_arm_q;
  logic [1:0]  cntl_sync1_q, cntl_sync2_q;
  logic        warn_prev_q;
  logic        warn_lat_q;
  logic [3:0]  intr_sync_q;
  logic [1:0]  trap_sync_q;
  logic        reset_exit_done_q;
  logic [1:0]  reset_delay_q;

  // -------------------------------------------------------------------------
  // Instruction Prefetch Buffer (4-entry FIFO) & Fetch / BTC Control
  // -------------------------------------------------------------------------
  logic [31:0] ipb_insn_q   [0:3];
  logic [31:0] ipb_pc_q     [0:3];
  logic        ipb_ierr_q   [0:3];
  logic        ipb_itlb_m_q [0:3];
  logic        ipb_itlb_p_q [0:3];
  logic [1:0]  ipb_head_q, ipb_tail_q;
  logic [2:0]  ipb_cnt_q;

  // Instruction fetch channel state
  logic [31:0] fetch_va_q;
  logic        delay_redir_pend_q;
  logic [31:0] delay_redir_tgt_q;

  logic        if_prim_v_q;
  logic [31:0] if_prim_va_q;
  logic [31:0] if_prim_pa_q;
  logic        if_prim_re_q;
  logic [1:0]  if_prim_pgm_q;
  logic        if_prim_sup_q;
  logic        if_prim_itlb_m_q;
  logic        if_prim_itlb_p_q;
  logic        if_prim_addr_held_q;

  logic        if_pipe_v_q;
  logic [31:0] if_pipe_va_q;
  logic [31:0] if_pipe_pa_q;
  logic        if_pipe_re_q;
  logic [1:0]  if_pipe_pgm_q;
  logic        if_pipe_sup_q;
  logic        if_pipe_itlb_m_q;
  logic        if_pipe_itlb_p_q;

  logic        if_burst_est_q;
  logic        if_burst_susp_q;
  logic        if_burst_react_q;

  // BTC fill state on non-sequential miss
  logic        btc_fill_active_q;
  logic        btc_fill_set_q;
  logic [4:0]  btc_fill_line_q;
  // Am29050 architectural extensions: Monitor mode, RMU0/1, Breakpoints 0/1, CC Accumulator
  logic [7:0]  rsn_q;
  logic [31:0] rma0_q, rmc0_q, rma1_q, rmc1_q;
  logic [31:0] spc0_q, spc1_q, spc2_q;
  logic [31:0] iba0_q, ibc0_q, iba1_q, ibc1_q;
  logic [31:0] cc_acc_q;
  logic        fpu_wait_q;
  logic [7:0]  fpu_dest_rc_q;
  logic [7:0]  fpu_op_q;
  logic        fpu_writes_gpr_q;
  logic [1:0]  btc_fill_cnt_q;

  // -------------------------------------------------------------------------
  // Data Channel & Trap Vector Fetch State
  // -------------------------------------------------------------------------
  logic        d_prim_v_q;
  logic        d_prim_is_load_q;
  logic        d_prim_is_loadset_q;
  logic        d_prim_loadset_wr_q;
  logic        d_prim_is_lock_q;
  logic        d_prim_is_mult_q;
  logic        d_prim_ce_q;
  logic        d_prim_sb_q;
  logic [2:0]  d_prim_opt_q;
  logic [1:0]  d_prim_dreqt_q;
  logic [1:0]  d_prim_pgm_q;
  logic        d_prim_sup_q;
  logic [31:0] d_prim_va_q;
  logic [31:0] d_prim_pa_q;
  logic [31:0] d_prim_wdata_q;
  logic [7:0]  d_prim_reg_q;
  logic [7:0]  d_prim_cr_q;
  logic        d_prim_is_vec_q;
  logic        d_prim_burst_est_q;
  logic        d_prim_addr_held_q;

  logic        d_pipe_v_q;
  logic        d_pipe_is_load_q;
  logic        d_pipe_is_lock_q;
  logic        d_pipe_ce_q;
  logic        d_pipe_sb_q;
  logic [2:0]  d_pipe_opt_q;
  logic [1:0]  d_pipe_dreqt_q;
  logic [1:0]  d_pipe_pgm_q;
  logic        d_pipe_sup_q;
  logic [31:0] d_pipe_va_q;
  logic [31:0] d_pipe_pa_q;
  logic [31:0] d_pipe_wdata_q;
  logic [7:0]  d_pipe_reg_q;

  logic        d_store_bus_hold_q;

  logic        vec_fetch_wait_q;
  logic        vec_fetch_pend_q;
  logic [31:0] vec_fetch_addr_q;
  logic        d_access_trap_q;
  logic        d_access_trap_ce_q;

  logic        bgrt_q;
  logic        binv_pulse_q;

  // -------------------------------------------------------------------------
  // Helper functions
  // -------------------------------------------------------------------------
  function automatic logic [7:0] resolve_abs_reg(
    input logic [7:0] rfield,
    input logic [7:0] ip_val,
    input logic [6:0] sp_w
  );
    if (rfield == 8'd0) begin
      resolve_abs_reg = ip_val;
    end else if (!rfield[7]) begin
      resolve_abs_reg = rfield;
    end else begin
      resolve_abs_reg = {1'b1, (sp_w + rfield[6:0])};
    end
  endfunction

  function automatic logic gpr_is_prot(
    input logic [3:0]  rbp_bank,
    input logic        sm,
    input logic [15:0] rbp
  );
    if (sm) gpr_is_prot = 1'b0;
    else    gpr_is_prot = rbp[rbp_bank];
  endfunction

  function automatic logic [31:0] read_gpr_abs(input logic [7:0] abs_r);
    if (abs_r == 8'd1) begin
      read_gpr_abs = sp_q;
    end else if (abs_r == 8'd2 || abs_r == 8'd3) begin
      read_gpr_abs = cc_acc_q;
    end else if (abs_r >= 8'd64 && abs_r <= 8'd127) begin
      read_gpr_abs = gpr_global_q[abs_r[5:0]];
    end else if (abs_r >= 8'd128) begin
      read_gpr_abs = gpr_local_q[abs_r[6:0]];
    end else begin
      read_gpr_abs = 32'd0;
    end
  endfunction

  function automatic logic [31:0] read_spr_val(input logic [7:0] idx);
    case (idx)
      SPR_VAB:  read_spr_val = vab_q;
      SPR_OPS:  read_spr_val = {16'd0, ops_q};
      SPR_CPS:  read_spr_val = {16'd0, cps_q};
      SPR_CFG:  read_spr_val = {CFG_PRL_VAL, 18'd0, cfg_q};
      SPR_CHA:  read_spr_val = cha_q;
      SPR_CHD:  read_spr_val = chd_q;
      SPR_CHC:  read_spr_val = chc_q;
      SPR_RBP:  read_spr_val = {16'd0, rbp_q};
      SPR_TMC:  read_spr_val = {8'd0, tmc_q};
      SPR_TMR:  read_spr_val = {5'd0, tmr_q};
      SPR_PC0:  read_spr_val = spr_pc0_q;
      SPR_PC1:  read_spr_val = spr_pc1_q;
      SPR_PC2:  read_spr_val = spr_pc2_q;
      SPR_MMUC: read_spr_val = {22'd0, mmuc_q};
      SPR_LRU:  read_spr_val = {25'd0, lru_q};
      8'd15:    read_spr_val = {24'd0, rsn_q};
      8'd16:    read_spr_val = rma0_q;
      8'd17:    read_spr_val = rmc0_q;
      8'd18:    read_spr_val = rma1_q;
      8'd19:    read_spr_val = rmc1_q;
      8'd20:    read_spr_val = spc0_q;
      8'd21:    read_spr_val = spc1_q;
      8'd22:    read_spr_val = spc2_q;
      8'd23:    read_spr_val = iba0_q;
      8'd24:    read_spr_val = ibc0_q;
      8'd25:    read_spr_val = iba1_q;
      8'd26:    read_spr_val = ibc1_q;
      SPR_IPC:  read_spr_val = {22'd0, ipc_q, 2'b00};
      SPR_IPA:  read_spr_val = {22'd0, ipa_q, 2'b00};
      SPR_IPB:  read_spr_val = {22'd0, ipb_q, 2'b00};
      SPR_Q:    read_spr_val = q_q;
      SPR_SR:   read_spr_val = {20'd0, sr_q};
      SPR_BPR:  read_spr_val = {30'd0, sr_q[6:5]};
      SPR_FCR:  read_spr_val = {27'd0, sr_q[4:0]};
      SPR_MC:   read_spr_val = {24'd0, chc_q[23:16]};
      SPR_FPE:  read_spr_val = {23'd0, fpe_q};
      SPR_INTE: read_spr_val = {30'd0, inte_q};
      SPR_FPS:  read_spr_val = {18'd0, fps_q};
      SPR_EXOP: read_spr_val = {24'd0, exop_q};
      default:  read_spr_val = 32'd0;
    endcase
  endfunction

  function automatic logic [31:0] align_load_word(
    input logic [31:0] raw_word,
    input logic [1:0]  addr_lo,
    input logic [2:0]  opt,
    input logic        dw,
    input logic        bo,
    input logic        sb
  );
    logic [4:0] bsh, hsh;
    logic [7:0] bval;
    logic [15:0] hval;
    bsh  = bo ? {addr_lo, 3'b000} : {~addr_lo, 3'b000};
    hsh  = bo ? (addr_lo[1] ? 5'd16 : 5'd0) : (addr_lo[1] ? 5'd0 : 5'd16);
    bval = 8'((raw_word >> bsh) & 32'hFF);
    hval = 16'((raw_word >> hsh) & 32'hFFFF);
    if (!dw) begin
      align_load_word = raw_word;
    end else if (opt == 3'b001) begin
      align_load_word = sb ? {{24{bval[7]}}, bval} : {24'd0, bval};
    end else if (opt == 3'b010) begin
      align_load_word = sb ? {{16{hval[15]}}, hval} : {16'd0, hval};
    end else begin
      align_load_word = raw_word;
    end
  endfunction

  function automatic logic [31:0] align_store_word(
    input logic [31:0] wdata,
    input logic [2:0]  opt,
    input logic        dw
  );
    if (!dw) begin
      align_store_word = wdata;
    end else if (opt == 3'b001) begin
      align_store_word = {4{wdata[7:0]}};
    end else if (opt == 3'b010) begin
      align_store_word = {2{wdata[15:0]}};
    end else begin
      align_store_word = wdata;
    end
  endfunction

  function automatic logic is_fpu_op(input logic [7:0] op);
    case (op)
      8'hE0, 8'hE1, 8'hE2, 8'hE3, 8'hE4, 8'hE5, 8'hE6,
      8'hE8, 8'hE9, 8'hEA, 8'hEB, 8'hEC, 8'hED, 8'hEE, 8'hEF,
      8'hF0, 8'hF1, 8'hF2, 8'hF3, 8'hF4, 8'hF5, 8'hF6, 8'hF7, 8'hF9:
        is_fpu_op = 1'b1;
      default:
        is_fpu_op = 1'b0;
    endcase
  endfunction

  function automatic logic is_trapping_arith_op(input logic [7:0] op);
    case (op)
      8'hDE, 8'hDF: is_trapping_arith_op = 1'b1;
      default:      is_trapping_arith_op = 1'b0;
    endcase
  endfunction

  function automatic logic is_reserved_emu_op(input logic [7:0] op);
    case (op)
      8'hD8, 8'hD9, 8'hDA, 8'hDB, 8'hDC, 8'hDD,
      8'hE7,
      8'hF8,
      8'hFA, 8'hFB, 8'hFC, 8'hFD, 8'hFE, 8'hFF:
        is_reserved_emu_op = 1'b1;
      default:
        is_reserved_emu_op = 1'b0;
    endcase
  endfunction

  // -------------------------------------------------------------------------
  // Submodules: MMU, BTC, ALU
  // -------------------------------------------------------------------------
  logic        mmu_lookup_en;
  logic        mmu_is_inst;
  logic        mmu_is_write;
  logic        mmu_is_loadset;
  logic        mmu_eff_sm;
  logic [31:0] mmu_vaddr;
  logic        mmu_hit;
  logic        mmu_prot_viol;
  logic [31:0] mmu_paddr;
  logic        mmu_io;
  logic [1:0]  mmu_pgm;
  logic [6:0]  mmu_lru_miss_val;

  logic [6:0]  tlb_reg_addr;
  logic        tlb_we;
  logic [31:0] tlb_wdata;
  logic [31:0] tlb_rdata;

  generate
    if (HAS_MMU) begin : gen_mmu
      amd_am29000_mmu u_mmu (
        .clk                 (clk),
        .rst_n               (rst_n),
        .tlb_reg_addr_i      (tlb_reg_addr),
        .tlb_we_i            (tlb_we),
        .tlb_wdata_i         (tlb_wdata),
        .tlb_rdata_o         (tlb_rdata),
        .ps_i                (mmuc_q[9:8]),
        .pid_i               (mmuc_q[7:0]),
        .lookup_en_i         (mmu_lookup_en),
        .lookup_is_inst_i    (mmu_is_inst),
        .lookup_is_write_i   (mmu_is_write),
        .lookup_is_loadset_i (mmu_is_loadset),
        .lookup_eff_sm_i     (mmu_eff_sm),
        .lookup_vaddr_i      (mmu_vaddr),
        .hit_o               (mmu_hit),
        .prot_viol_o         (mmu_prot_viol),
        .paddr_o             (mmu_paddr),
        .io_o                (mmu_io),
        .pgm_o               (mmu_pgm),
        .lru_miss_val_o      (mmu_lru_miss_val)
      );
    end else begin : gen_no_mmu
      logic unused_no_mmu;
      assign unused_no_mmu = (^tlb_reg_addr) ^ tlb_we ^ (^tlb_wdata) ^ mmu_lookup_en ^
                             mmu_is_inst ^ mmu_is_write ^ mmu_is_loadset ^ mmu_eff_sm ^ (^mmu_vaddr);
      assign tlb_rdata        = 32'd0;
      assign mmu_hit          = 1'b0;
      assign mmu_prot_viol    = 1'b0;
      assign mmu_paddr        = mmu_vaddr;
      assign mmu_io           = 1'b0;
      assign mmu_pgm          = 2'b00;
      assign mmu_lru_miss_val = 7'd0;
    end
  endgenerate

  logic        btc_inv_all;
  logic [29:0] btc_lookup_waddr;
  logic [1:0]  btc_lookup_space;
  logic        btc_hit;
  logic        btc_hit_set;
  logic [3:0]  btc_hit_valid;
  logic [31:0] btc_hw0, btc_hw1, btc_hw2, btc_hw3;
  logic        btc_alloc_en;
  logic [29:0] btc_alloc_waddr;
  logic [1:0]  btc_alloc_space;
  logic        btc_alloc_set;
  logic        btc_fill_en;
  logic        btc_fill_set;
  logic [4:0]  btc_fill_line;
  logic [1:0]  btc_fill_widx;
  logic [31:0] btc_fill_insn;

  generate
    if (HAS_BTC) begin : gen_btc
      amd_am29050_btc u_btc (
        .clk             (clk),
        .rst_n           (rst_n),
        .invalidate_all_i(btc_inv_all),
        .cd_active_i     (cfg_cd_act_q),
        .lookup_waddr_i  (btc_lookup_waddr),
        .lookup_space_i  (btc_lookup_space),
        .hit_o           (btc_hit),
        .hit_set_o       (btc_hit_set),
        .hit_valid_o     (btc_hit_valid),
        .hit_word0_o     (btc_hw0),
        .hit_word1_o     (btc_hw1),
        .hit_word2_o     (btc_hw2),
        .hit_word3_o     (btc_hw3),
        .alloc_en_i      (btc_alloc_en),
        .alloc_waddr_i   (btc_alloc_waddr),
        .alloc_space_i   (btc_alloc_space),
        .alloc_set_o     (btc_alloc_set),
        .fill_en_i       (btc_fill_en),
        .fill_set_i      (btc_fill_set),
        .fill_line_i     (btc_fill_line),
        .fill_word_idx_i (btc_fill_widx),
        .fill_insn_i     (btc_fill_insn)
      );
    end else begin : gen_no_btc
      logic unused_no_btc;
      assign unused_no_btc = btc_inv_all ^ (^btc_lookup_waddr) ^ (^btc_lookup_space) ^
                             btc_alloc_en ^ (^btc_alloc_waddr) ^ (^btc_alloc_space) ^
                             btc_fill_en ^ btc_fill_set ^ (^btc_fill_line) ^ (^btc_fill_widx) ^ (^btc_fill_insn);
      assign btc_hit       = 1'b0;
      assign btc_hit_set   = 1'b0;
      assign btc_hit_valid = 4'b0000;
      assign btc_hw0       = 32'd0;
      assign btc_hw1       = 32'd0;
      assign btc_hw2       = 32'd0;
      assign btc_hw3       = 32'd0;
      assign btc_alloc_set = 1'b0;
    end
  endgenerate

  // Integrated IEEE-754 Single/Double-Precision FPU (Am29050)
  logic        fpu_start;
  logic        fpu_busy;
  logic        fpu_done;
  logic        fpu_is_dp_res;
  logic [63:0] fpu_res;
  logic [4:0]  fpu_flags;
  logic        op_is_fpu;
  logic        fpu_a_is_dp, fpu_b_is_dp;
  logic [63:0] fpu_a_val, fpu_b_val;
  logic        fpu_writes_gpr;

  assign op_is_fpu = is_fpu_op(op_d);
  assign fpu_a_is_dp = (op_d == 8'hF1) || (op_d == 8'hF3) || (op_d == 8'hF5) || (op_d == 8'hF7) ||
                       (op_d == 8'hEB) || (op_d == 8'hED) || (op_d == 8'hEF) ||
                       (op_d == 8'hE3) || (op_d == 8'hE9) ||
                       ((op_d == 8'hE4) && rb_f_d[2]) ||
                       (((op_d == 8'hE5) || (op_d == 8'hE6)) && rb_f_d[0]) ||
                       ((op_d == 8'hE1) && (rb_f_d[1:0] == 2'b10));
  assign fpu_b_is_dp = (op_d == 8'hF1) || (op_d == 8'hF3) || (op_d == 8'hF5) || (op_d == 8'hF7) ||
                       (op_d == 8'hEB) || (op_d == 8'hED) || (op_d == 8'hEF) ||
                       (op_d == 8'hE3) || (op_d == 8'hE9);
  assign fpu_writes_gpr = op_is_fpu && (op_d != 8'hE4) && (op_d != 8'hE2) && (op_d != 8'hE3);
  assign fpu_a_val = fpu_a_is_dp ? {srca_val, read_gpr_abs(abs_ra + 8'd1)} : {32'd0, srca_val};
  assign fpu_b_val = (op_d == 8'hE0 || op_d == 8'hE1 || op_d == 8'hE4 || op_d == 8'hE5 || op_d == 8'hE6)
                     ? {56'd0, rb_f_d}
                     : (fpu_b_is_dp ? {srcb_raw, read_gpr_abs(abs_rb + 8'd1)} : {32'd0, srcb_raw});

  amd_am29050_fpu u_fpu (
    .clk         (clk),
    .rst_n       (rst_n),
    .start_i     (fpu_start),
    .op_i        (op_d),
    .rc_f_i      (rc_f_d),
    .a_i         (fpu_a_val),
    .b_i         (fpu_b_val),
    .rnd_i       (fpe_q[1:0]),
    .busy_o      (fpu_busy),
    .done_o      (fpu_done),
    .is_dp_res_o (fpu_is_dp_res),
    .res_o       (fpu_res),
    .flags_o     (fpu_flags)
  );

  // Region Mapping Units (RMA0/RMC0, RMA1/RMC1) evaluated in parallel with TLB
  logic        rmu_hit, rmu_prot_viol, rmu_io;
  logic [31:0] rmu_paddr;
  logic [1:0]  rmu_pgm;
  always_comb begin
    logic r0_en, r1_en, r0_m, r1_m, r0_p, r1_p;
    logic [15:0] r0_mask, r1_mask;
    r0_en   = rmc0_q[15];
    r1_en   = rmc1_q[15];
    r0_mask = 16'hFFFF << rmc0_q[3:0];
    r1_mask = 16'hFFFF << rmc1_q[3:0];
    r0_m    = r0_en && ((mmu_vaddr[31:16] & r0_mask) == (rmc0_q[31:16] & r0_mask));
    r1_m    = r1_en && ((mmu_vaddr[31:16] & r1_mask) == (rmc1_q[31:16] & r1_mask));
    r0_p = mmu_is_inst   ? !(mmu_eff_sm ? rmc0_q[12] : rmc0_q[9]) :
           mmu_is_loadset ? !(mmu_eff_sm ? (rmc0_q[14] && rmc0_q[13]) : (rmc0_q[11] && rmc0_q[10])) :
           mmu_is_write  ? !(mmu_eff_sm ? rmc0_q[13] : rmc0_q[10]) :
                           !(mmu_eff_sm ? rmc0_q[14] : rmc0_q[11]);
    r1_p = mmu_is_inst   ? !(mmu_eff_sm ? rmc1_q[12] : rmc1_q[9]) :
           mmu_is_loadset ? !(mmu_eff_sm ? (rmc1_q[14] && rmc1_q[13]) : (rmc1_q[11] && rmc1_q[10])) :
           mmu_is_write  ? !(mmu_eff_sm ? rmc1_q[13] : rmc1_q[10]) :
                           !(mmu_eff_sm ? rmc1_q[14] : rmc1_q[11]);
    if (r0_m) begin
      rmu_hit       = 1'b1;
      rmu_prot_viol = r0_p;
      rmu_paddr     = {(rma0_q[31:16] & r0_mask) | (mmu_vaddr[31:16] & ~r0_mask), mmu_vaddr[15:0]};
      rmu_io        = rmc0_q[8];
      rmu_pgm       = rmc0_q[7:6];
    end else if (r1_m) begin
      rmu_hit       = 1'b1;
      rmu_prot_viol = r1_p;
      rmu_paddr     = {(rma1_q[31:16] & r1_mask) | (mmu_vaddr[31:16] & ~r1_mask), mmu_vaddr[15:0]};
      rmu_io        = rmc1_q[8];
      rmu_pgm       = rmc1_q[7:6];
    end else begin
      rmu_hit       = 1'b0;
      rmu_prot_viol = 1'b0;
      rmu_paddr     = mmu_vaddr;
      rmu_io        = 1'b0;
      rmu_pgm       = 2'b00;
    end
  end

  logic        eff_mmu_hit, eff_mmu_prot, eff_mmu_io;
  logic [31:0] eff_mmu_paddr;
  logic [1:0]  eff_mmu_pgm;
  assign eff_mmu_hit   = rmu_hit || mmu_hit;
  assign eff_mmu_prot  = rmu_hit ? rmu_prot_viol : mmu_prot_viol;
  assign eff_mmu_paddr = rmu_hit ? rmu_paddr     : mmu_paddr;
  assign eff_mmu_io    = rmu_hit ? rmu_io        : mmu_io;
  assign eff_mmu_pgm   = rmu_hit ? rmu_pgm       : mmu_pgm;

  logic ibp_hit;
  assign ibp_hit = (ibc0_q[0] && (cur_pc == iba0_q)) || (ibc1_q[0] && (cur_pc == iba1_q));

  // Unused BTC hit_set output (read for clean lint)
  logic unused_btc_hit_set;
  assign unused_btc_hit_set = btc_hit_set;

  // Current instruction at IPB head (or Load Test Instruction i_i)
  logic in_load_test_mode;
  assign in_load_test_mode = (cntl_sync2_q == 2'b00);

  logic        insn_avail;
  logic [31:0] cur_insn;
  logic [31:0] cur_pc;
  logic        cur_ierr;
  logic        cur_itlb_m;
  logic        cur_itlb_p;

  assign insn_avail = in_load_test_mode ? 1'b1 : (ipb_cnt_q != 3'd0);
  assign cur_insn   = in_load_test_mode ? i_i   : ipb_insn_q[ipb_head_q];
  assign cur_pc     = in_load_test_mode ? pc1_q : ipb_pc_q[ipb_head_q];
  assign cur_ierr   = in_load_test_mode ? 1'b0  : ipb_ierr_q[ipb_head_q];
  assign cur_itlb_m = in_load_test_mode ? 1'b0  : ipb_itlb_m_q[ipb_head_q];
  assign cur_itlb_p = in_load_test_mode ? 1'b0  : ipb_itlb_p_q[ipb_head_q];

  logic [7:0]  op_d, rc_f_d, ra_f_d, rb_f_d;
  logic [15:0] imm16_d;
  assign op_d    = cur_insn[31:24];
  assign rc_f_d  = cur_insn[23:16];
  assign ra_f_d  = cur_insn[15:8];
  assign rb_f_d  = cur_insn[7:0];
  assign imm16_d = {rc_f_d, rb_f_d};

  logic [7:0] abs_ra, abs_rb, abs_rc;
  assign abs_ra = resolve_abs_reg(ra_f_d, ipa_q, sp_q[8:2]);
  assign abs_rb = resolve_abs_reg(rb_f_d, ipb_q, sp_q[8:2]);
  assign abs_rc = resolve_abs_reg(rc_f_d, ipc_q, sp_q[8:2]);

  logic [31:0] srca_val, srcb_raw, srcb_val;
  assign srca_val = read_gpr_abs(abs_ra);
  assign srcb_raw = read_gpr_abs(abs_rb);
  assign srcb_val = op_d[0] ? {24'd0, rb_f_d} : srcb_raw;

  logic [31:0] alu_res;
  logic        alu_we_rc, alu_we_ra;
  logic [31:0] alu_q_next;
  logic        alu_we_q;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [11:0] alu_sr_next;
  /* verilator lint_on UNUSEDSIGNAL */
  logic        alu_sr_vncz, alu_sr_nz, alu_sr_div0, alu_sr_div;
  logic        alu_trap_oor, alu_trap_assert, alu_trap_assert_prot;
  logic [7:0]  alu_assert_vec;

  amd_am29000_alu u_alu (
    .op_i               (op_d),
    .rc_f_i             (rc_f_d),
    .rb_f_i             (rb_f_d),
    .srca_i             (srca_val),
    .srcb_i             (srcb_val),
    .q_i                (q_q),
    .sr_i               (sr_q),
    .bo_i               (cfg_q[CFG_BO_BIT]),
    .sm_i               (cps_q[CPS_SM_BIT]),
    .result_o           (alu_res),
    .we_rc_o            (alu_we_rc),
    .we_ra_o            (alu_we_ra),
    .q_next_o           (alu_q_next),
    .we_q_o             (alu_we_q),
    .sr_next_o          (alu_sr_next),
    .sr_update_vncz_o   (alu_sr_vncz),
    .sr_update_nz_o     (alu_sr_nz),
    .sr_update_div0_o   (alu_sr_div0),
    .sr_update_div_o    (alu_sr_div),
    .trap_oor_o         (alu_trap_oor),
    .trap_assert_o      (alu_trap_assert),
    .trap_assert_prot_o (alu_trap_assert_prot),
    .assert_vec_o       (alu_assert_vec)
  );

  // -------------------------------------------------------------------------
  // Instruction Classification & Hazard / Stall Detection
  // -------------------------------------------------------------------------
  logic sm_mode, fz_mode, da_mode, di_mode;
  assign sm_mode = cps_q[CPS_SM_BIT];
  assign fz_mode = cps_q[CPS_FZ_BIT];
  assign da_mode = cps_q[CPS_DA_BIT];
  assign di_mode = cps_q[CPS_DI_BIT];

  logic is_single_ls, is_mult_ls, is_any_ls;
  logic is_load_op, is_store_op, is_loadset_op, is_lock_op;
  logic ls_ce, ls_as, ls_pa, ls_sa, ls_sb;
  logic [2:0] ls_opt;

  assign is_single_ls  = (op_d == 8'h16 || op_d == 8'h17 || op_d == 8'h06 || op_d == 8'h07 ||
                          op_d == 8'h26 || op_d == 8'h27 || op_d == 8'h1E || op_d == 8'h1F ||
                          op_d == 8'h0E || op_d == 8'h0F);
  assign is_mult_ls    = (op_d == 8'h36 || op_d == 8'h37 || op_d == 8'h3E || op_d == 8'h3F);
  assign is_any_ls     = is_single_ls || is_mult_ls;
  assign is_load_op    = (op_d == 8'h16 || op_d == 8'h17 || op_d == 8'h06 || op_d == 8'h07 ||
                          op_d == 8'h26 || op_d == 8'h27 || op_d == 8'h36 || op_d == 8'h37);
  assign is_store_op   = is_any_ls && !is_load_op;
  assign is_loadset_op = (op_d == 8'h26 || op_d == 8'h27);
  assign is_lock_op    = (op_d == 8'h06 || op_d == 8'h07 || op_d == 8'h0E || op_d == 8'h0F ||
                          op_d == 8'h26 || op_d == 8'h27);
  assign ls_ce         = rc_f_d[7];
  assign ls_as         = rc_f_d[6];
  assign ls_pa         = rc_f_d[5];
  assign ls_sa         = rc_f_d[5]; // Coprocessor SA bit shares bit 21 (Ch 6.1.2)
  assign ls_sb         = rc_f_d[4];
  assign ls_opt        = rc_f_d[2:0];

  logic reads_ra, reads_rb, writes_rc, writes_ra;
  logic is_branch_op, branch_taken;
  logic [31:0] branch_target;

  always_comb begin
    reads_ra      = 1'b0;
    reads_rb      = 1'b0;
    writes_rc     = 1'b0;
    writes_ra     = 1'b0;
    is_branch_op  = 1'b0;
    branch_taken  = 1'b0;
    branch_target = 32'd0;

    case (op_d)
      8'h01, 8'h03: begin writes_ra = 1'b1; end
      8'h02:        begin reads_ra = 1'b1; writes_ra = 1'b1; end
      8'h04:        begin end
      8'h08, 8'h09: begin reads_rb = !op_d[0]; writes_rc = 1'b1; end
      8'h0A, 8'h0B, 8'h0C, 8'h0D,
      8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15, 8'h18, 8'h19, 8'h1A, 8'h1B, 8'h1C, 8'h1D,
      8'h20, 8'h21, 8'h22, 8'h23, 8'h24, 8'h25, 8'h28, 8'h29, 8'h2A, 8'h2B, 8'h2C, 8'h2D,
      8'h2E, 8'h2F,
      8'h30, 8'h31, 8'h32, 8'h33, 8'h34, 8'h35, 8'h38, 8'h39, 8'h3A, 8'h3B, 8'h3C, 8'h3D,
      8'h40, 8'h41, 8'h42, 8'h43, 8'h44, 8'h45, 8'h46, 8'h47,
      8'h48, 8'h49, 8'h4A, 8'h4B, 8'h4C, 8'h4D, 8'h4E, 8'h4F,
      8'h60, 8'h61, 8'h62, 8'h63,
      8'h64, 8'h65, 8'h66, 8'h67, 8'h6A, 8'h6B, 8'h6C, 8'h6D, 8'h6E, 8'h6F,
      8'h74, 8'h75,
      8'h78, 8'h79, 8'h7A, 8'h7B, 8'h7C, 8'h7D,
      8'h80, 8'h81, 8'h82, 8'h83, 8'h86, 8'h87,
      8'h90, 8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97,
      8'h98, 8'h99, 8'h9A, 8'h9B, 8'h9C, 8'h9D: begin
        reads_ra  = 1'b1;
        reads_rb  = !op_d[0];
        writes_rc = 1'b1;
      end
      8'h68, 8'h69, 8'h7E: begin
        reads_ra  = (op_d == 8'h7E);
        reads_rb  = (op_d != 8'h7E) && !op_d[0];
        writes_rc = 1'b1;
      end
      8'h50, 8'h51, 8'h52, 8'h53, 8'h54, 8'h55, 8'h56, 8'h57,
      8'h58, 8'h59, 8'h5A, 8'h5B, 8'h5C, 8'h5D, 8'h5E, 8'h5F,
      8'h70, 8'h71, 8'h72, 8'h73: begin
        reads_ra = 1'b1;
        reads_rb = !op_d[0];
      end
      8'h16, 8'h17, 8'h06, 8'h07, 8'h26, 8'h27, 8'h36, 8'h37: begin
        reads_rb  = !op_d[0];
        writes_ra = 1'b1;
      end
      8'h1E, 8'h1F, 8'h0E, 8'h0F, 8'h3E, 8'h3F: begin
        reads_ra = 1'b1;
        reads_rb = !op_d[0];
      end
      8'hC6: begin writes_rc = 1'b1; end
      8'hCE: begin reads_rb  = 1'b1; end
      8'hB6: begin reads_ra  = 1'b1; writes_rc = 1'b1; end
      8'hBE: begin reads_ra  = 1'b1; reads_rb  = 1'b1; end
      8'h9E: begin reads_ra  = 1'b1; reads_rb  = 1'b1; end
      8'hD7: begin reads_ra  = 1'b1; reads_rb  = 1'b1; end
      8'hA0, 8'hA1: begin
        is_branch_op  = 1'b1;
        branch_taken  = 1'b1;
        branch_target = op_d[0] ? {14'd0, imm16_d, 2'b00}
                                : (cur_pc + {{14{imm16_d[15]}}, imm16_d, 2'b00});
      end
      8'hA4, 8'hA5: begin
        reads_ra      = 1'b1;
        is_branch_op  = 1'b1;
        branch_taken  = !srca_val[31];
        branch_target = op_d[0] ? {14'd0, imm16_d, 2'b00}
                                : (cur_pc + {{14{imm16_d[15]}}, imm16_d, 2'b00});
      end
      8'hAC, 8'hAD: begin
        reads_ra      = 1'b1;
        is_branch_op  = 1'b1;
        branch_taken  = srca_val[31];
        branch_target = op_d[0] ? {14'd0, imm16_d, 2'b00}
                                : (cur_pc + {{14{imm16_d[15]}}, imm16_d, 2'b00});
      end
      8'hA8, 8'hA9: begin
        writes_ra     = 1'b1;
        is_branch_op  = 1'b1;
        branch_taken  = 1'b1;
        branch_target = op_d[0] ? {14'd0, imm16_d, 2'b00}
                                : (cur_pc + {{14{imm16_d[15]}}, imm16_d, 2'b00});
      end
      8'hB4, 8'hB5: begin
        reads_ra      = 1'b1;
        writes_ra     = 1'b1;
        is_branch_op  = 1'b1;
        branch_taken  = !srca_val[31];
        branch_target = op_d[0] ? {14'd0, imm16_d, 2'b00}
                                : (cur_pc + {{14{imm16_d[15]}}, imm16_d, 2'b00});
      end
      8'hC0: begin
        reads_rb      = 1'b1;
        is_branch_op  = 1'b1;
        branch_taken  = 1'b1;
        branch_target = {srcb_raw[31:2], 2'b00};
      end
      8'hC4: begin
        reads_ra      = 1'b1;
        reads_rb      = 1'b1;
        is_branch_op  = 1'b1;
        branch_taken  = !srca_val[31];
        branch_target = {srcb_raw[31:2], 2'b00};
      end
      8'hCC: begin
        reads_ra      = 1'b1;
        reads_rb      = 1'b1;
        is_branch_op  = 1'b1;
        branch_taken  = srca_val[31];
        branch_target = {srcb_raw[31:2], 2'b00};
      end
      8'hE0: begin writes_rc = 1'b1; end
      8'hE1, 8'hE5, 8'hE6: begin reads_ra = 1'b1; writes_rc = 1'b1; end
      8'hE2, 8'hE3: begin reads_ra = 1'b1; reads_rb = 1'b1; end
      8'hE4: begin reads_ra = 1'b1; end
      8'hE8, 8'hE9, 8'hEA, 8'hEB, 8'hEC, 8'hED, 8'hEE, 8'hEF,
      8'hF0, 8'hF1, 8'hF2, 8'hF3, 8'hF4, 8'hF5, 8'hF6, 8'hF7, 8'hF9: begin
        reads_ra = 1'b1; reads_rb = 1'b1; writes_rc = 1'b1;
      end
      8'hC8: begin
        reads_rb      = 1'b1;
        writes_ra     = 1'b1;
        is_branch_op  = 1'b1;
        branch_taken  = 1'b1;
        branch_target = {srcb_raw[31:2], 2'b00};
      end
      default: ;
    endcase
  end

  logic is_defined_insn;
  always_comb begin
    is_defined_insn = 1'b0;
    case (op_d)
      8'h01, 8'h02, 8'h03, 8'h04,
      8'h06, 8'h07, 8'h08, 8'h09, 8'h0A, 8'h0B, 8'h0C, 8'h0D, 8'h0E, 8'h0F,
      8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15, 8'h16, 8'h17, 8'h18, 8'h19, 8'h1A, 8'h1B, 8'h1C, 8'h1D, 8'h1E, 8'h1F,
      8'h20, 8'h21, 8'h22, 8'h23, 8'h24, 8'h25, 8'h26, 8'h27, 8'h28, 8'h29, 8'h2A, 8'h2B, 8'h2C, 8'h2D, 8'h2E, 8'h2F,
      8'h30, 8'h31, 8'h32, 8'h33, 8'h34, 8'h35, 8'h36, 8'h37, 8'h38, 8'h39, 8'h3A, 8'h3B, 8'h3C, 8'h3D, 8'h3E, 8'h3F,
      8'h40, 8'h41, 8'h42, 8'h43, 8'h44, 8'h45, 8'h46, 8'h47, 8'h48, 8'h49, 8'h4A, 8'h4B, 8'h4C, 8'h4D, 8'h4E, 8'h4F,
      8'h50, 8'h51, 8'h52, 8'h53, 8'h54, 8'h55, 8'h56, 8'h57, 8'h58, 8'h59, 8'h5A, 8'h5B, 8'h5C, 8'h5D, 8'h5E, 8'h5F,
      8'h60, 8'h61, 8'h62, 8'h63, 8'h64, 8'h65, 8'h66, 8'h67, 8'h68, 8'h69, 8'h6A, 8'h6B, 8'h6C, 8'h6D, 8'h6E, 8'h6F,
      8'h70, 8'h71, 8'h72, 8'h73, 8'h74, 8'h75, 8'h78, 8'h79, 8'h7A, 8'h7B, 8'h7C, 8'h7D, 8'h7E,
      8'h80, 8'h81, 8'h82, 8'h83, 8'h86, 8'h87, 8'h88, 8'h89, 8'h8C,
      8'h90, 8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97, 8'h98, 8'h99, 8'h9A, 8'h9B, 8'h9C, 8'h9D, 8'h9E, 8'h9F,
      8'hA0, 8'hA1, 8'hA4, 8'hA5, 8'hA8, 8'hA9, 8'hAC, 8'hAD,
      8'hB4, 8'hB5, 8'hB6, 8'hBE,
      8'hC0, 8'hC4, 8'hC6, 8'hC8, 8'hCC, 8'hCE,
      8'hD7:
        is_defined_insn = 1'b1;
      default:
        is_defined_insn = is_fpu_op(op_d) || is_trapping_arith_op(op_d) || is_reserved_emu_op(op_d);
    endcase
  end

  logic gpr_prot_fault, spr_prot_fault, priv_op_fault, emu_prot_fault, pa_prot_fault;
  assign gpr_prot_fault = (reads_ra  && gpr_is_prot(abs_ra[7:4], sm_mode, rbp_q)) ||
                          (reads_rb  && gpr_is_prot(abs_rb[7:4], sm_mode, rbp_q)) ||
                          (writes_ra && gpr_is_prot(abs_ra[7:4], sm_mode, rbp_q)) ||
                          (writes_rc && gpr_is_prot(abs_rc[7:4], sm_mode, rbp_q)) ||
                          ((op_d == 8'h9E) && gpr_is_prot(abs_rc[7:4], sm_mode, rbp_q));
  assign spr_prot_fault = ((op_d == 8'h04 || op_d == 8'hC6 || op_d == 8'hCE) &&
                           !sm_mode && (ra_f_d <= 8'd14));
  assign priv_op_fault  = !sm_mode && (
                            (op_d == 8'hB6 || op_d == 8'hBE || op_d == 8'h88 || op_d == 8'h8C) ||
                            (op_d == 8'h89 && !halted_from_rst_q)
                          );
  assign emu_prot_fault = (op_d == 8'hD7) && !sm_mode && (rc_f_d < 8'd64);
  assign pa_prot_fault  = is_any_ls && !ls_ce && ls_pa && !sm_mode;

  logic any_prot_fault;
  assign any_prot_fault = gpr_prot_fault || spr_prot_fault || priv_op_fault ||
                          emu_prot_fault || pa_prot_fault || alu_trap_assert_prot;

  logic data_unaligned_fault;
  assign data_unaligned_fault = is_single_ls && !ls_ce && !ls_as && cps_q[CPS_TU_BIT] &&
                                (((ls_opt == 3'b000) && (srcb_val[1:0] != 2'b00)) ||
                                 ((ls_opt == 3'b010) && (srcb_val[0]   != 1'b0)));

  // Channel completion flags
  logic d_prim_done, d_prim_err;
  assign d_prim_done = d_prim_v_q &&
                       ((d_prim_ce_q && (!d_prim_is_load_q || d_prim_loadset_wr_q))
                        ? !cda_n_i : !drdy_n_i);
  assign d_prim_err  = d_prim_v_q && !derr_n_i;

  logic d_prim_finishing_now;
  assign d_prim_finishing_now = d_prim_v_q && !d_pipe_v_q && !vec_fetch_pend_q &&
                                (d_prim_err || (d_prim_done && !d_prim_is_vec_q &&
                                 !(d_prim_is_loadset_q && !d_prim_loadset_wr_q) &&
                                 !(d_prim_is_mult_q && (d_prim_cr_q != 8'd0))));

  logic if_prim_done, if_prim_err;
  assign if_prim_done = if_prim_v_q && !if_burst_react_q && !irdy_n_i;
  assign if_prim_err  = if_prim_v_q && !if_burst_react_q && !ierr_n_i;

  logic if_prim_finishing_now;
  assign if_prim_finishing_now = if_prim_v_q && !if_pipe_v_q && !if_burst_est_q &&
                                 (if_prim_done || if_prim_err);

  logic prim_load_pend, pipe_load_pend;
  assign prim_load_pend = d_prim_v_q && d_prim_is_load_q;
  assign pipe_load_pend = d_pipe_v_q && d_pipe_is_load_q;

  logic load_dep_stall;
  assign load_dep_stall = (d_prim_v_q && (d_prim_is_mult_q || op_d == 8'h88 || op_d == 8'h8C || op_d == 8'h89)) ||
                          (prim_load_pend && (
                            (reads_ra  && (abs_ra == d_prim_reg_q)) ||
                            (reads_rb  && (abs_rb == d_prim_reg_q)) ||
                            (writes_ra && (abs_ra == d_prim_reg_q)) ||
                            (writes_rc && (abs_rc == d_prim_reg_q)) ||
                            ((op_d == 8'hC6 || op_d == 8'hCE || op_d == 8'h04) &&
                             (ra_f_d == SPR_CHA || ra_f_d == SPR_CHD || ra_f_d == SPR_CHC))
                          )) ||
                          (pipe_load_pend && (
                            (reads_ra  && (abs_ra == d_pipe_reg_q)) ||
                            (reads_rb  && (abs_rb == d_pipe_reg_q)) ||
                            (writes_ra && (abs_ra == d_pipe_reg_q)) ||
                            (writes_rc && (abs_rc == d_pipe_reg_q)) ||
                            ((op_d == 8'hC6 || op_d == 8'hCE || op_d == 8'h04) &&
                             (ra_f_d == SPR_CHA || ra_f_d == SPR_CHD || ra_f_d == SPR_CHC))
                          ));

  logic ls_chan_stall;
  logic can_pipeline_ls;
  assign can_pipeline_ls = d_prim_v_q && !d_prim_finishing_now && !d_pipe_v_q && !pen_n_i &&
                           !d_prim_is_loadset_q && !d_prim_is_mult_q && !d_prim_is_vec_q &&
                           !(d_prim_is_load_q && is_store_op) &&
                           !is_loadset_op && !is_mult_ls;
  assign ls_chan_stall   = is_any_ls && d_prim_v_q && !d_prim_finishing_now && !can_pipeline_ls;

  logic d_want_abus;
  assign d_want_abus = !bgrt_q && (
                         (d_prim_v_q && d_prim_addr_held_q && !d_prim_burst_est_q) ||
                         (d_pipe_v_q && !d_prim_addr_held_q)
                       );

  logic        exec_need_dtlb;
  logic        if_need_itlb;
  logic        if_can_issue;
  logic        mode_halt_req, mode_step_req;
  assign mode_halt_req = (cntl_sync2_q == 2'b10);
  assign mode_step_req = (cntl_sync2_q == 2'b01);

  logic [2:0] ipb_inflight;
  assign ipb_inflight = {2'b00, if_prim_v_q} + {2'b00, if_pipe_v_q};

  logic ipb_has_room;
  assign ipb_has_room = (({1'b0, ipb_cnt_q} + {1'b0, ipb_inflight}) < 4'd4);

  assign exec_need_dtlb = HAS_MMU && insn_avail && !halted_q && !cps_q[CPS_WM_BIT] && !vec_fetch_wait_q &&
                          reset_exit_done_q && is_any_ls && !ls_ce && !ls_as &&
                          !cps_q[CPS_PD_BIT] && !(sm_mode && ls_pa) &&
                          !any_prot_fault && !data_unaligned_fault &&
                          !load_dep_stall && !ls_chan_stall;

  logic arb_grant_now;
  assign arb_grant_now  = !bgrt_q && !breq_n_i && lock_n_o && !d_prim_v_q && !if_prim_v_q;

  assign if_need_itlb   = HAS_MMU && !cps_q[CPS_RE_BIT] && !cps_q[CPS_PI_BIT];
  assign if_can_issue   = reset_exit_done_q && !halted_q && !cps_q[CPS_WM_BIT] &&
                          !vec_fetch_wait_q && !in_load_test_mode && !bgrt_q && !arb_grant_now &&
                          !binv_pulse_q && !mode_halt_req && !(mode_step_req && !step_arm_q) &&
                          ipb_has_room && !if_burst_est_q &&
                          (!if_prim_v_q || if_prim_finishing_now || (!if_pipe_v_q && !pen_n_i));

  always_comb begin
    mmu_lookup_en  = 1'b0;
    mmu_is_inst    = 1'b0;
    mmu_is_write   = 1'b0;
    mmu_is_loadset = 1'b0;
    mmu_eff_sm     = sm_mode;
    mmu_vaddr      = 32'd0;
    if (exec_need_dtlb) begin
      mmu_lookup_en  = 1'b1;
      mmu_is_inst    = 1'b0;
      mmu_is_write   = is_store_op;
      mmu_is_loadset = is_loadset_op;
      mmu_eff_sm     = sm_mode;
      mmu_vaddr      = srcb_val;
    end else if (if_can_issue && if_need_itlb) begin
      mmu_lookup_en  = 1'b1;
      mmu_is_inst    = 1'b1;
      mmu_is_write   = 1'b0;
      mmu_is_loadset = 1'b0;
      mmu_eff_sm     = sm_mode;
      mmu_vaddr      = fetch_va_q;
    end
  end

  // Async interrupts & traps (Priorities 5..12)
  logic [3:0] active_intrs;
  logic       irq_masked_hit;
  logic [7:0] irq_hit_vec;
  logic       async_event_hit;
  logic [7:0] async_event_vec;

  assign active_intrs = ~intr_sync_q;

  always_comb begin
    irq_masked_hit = 1'b0;
    irq_hit_vec    = 8'd0;
    if (!di_mode) begin
      if (active_intrs[0]) begin
        irq_masked_hit = 1'b1; irq_hit_vec = VEC_INTR0;
      end else if (active_intrs[1] && (cps_q[3:2] >= 2'd1)) begin
        irq_masked_hit = 1'b1; irq_hit_vec = VEC_INTR1;
      end else if (active_intrs[2] && (cps_q[3:2] >= 2'd2)) begin
        irq_masked_hit = 1'b1; irq_hit_vec = VEC_INTR2;
      end else if (active_intrs[3] && (cps_q[3:2] == 2'd3)) begin
        irq_masked_hit = 1'b1; irq_hit_vec = VEC_INTR3;
      end
    end

    async_event_hit = 1'b0;
    async_event_vec = 8'd0;
    if (!da_mode) begin
      if (!trap_sync_q[0]) begin
        async_event_hit = 1'b1; async_event_vec = VEC_TRAP0;
      end else if (!trap_sync_q[1]) begin
        async_event_hit = 1'b1; async_event_vec = VEC_TRAP1;
      end else if (irq_masked_hit) begin
        async_event_hit = 1'b1; async_event_vec = irq_hit_vec;
      end else if (tmr_q[25] && tmr_q[24]) begin
        async_event_hit = 1'b1; async_event_vec = VEC_TIMER;
      end else if (cps_q[CPS_TP_BIT]) begin
        async_event_hit = 1'b1; async_event_vec = VEC_TRACE;
      end
    end
  end


  // Execute commit gate for side-effect submodules (TLB write, BTC inv)
  logic exec_will_pop;
  assign exec_will_pop = reset_exit_done_q && !warn_lat_q && !vec_fetch_wait_q && !fpu_wait_q &&
                         !((halted_q && !in_load_test_mode) || mode_halt_req || (mode_step_req && !step_arm_q)) &&
                         !d_access_trap_q && !(async_event_hit && !d_prim_v_q) &&
                         !cps_q[CPS_WM_BIT] && insn_avail && !load_dep_stall && !ls_chan_stall;

  logic exec_commit;
  assign exec_commit = exec_will_pop && !cur_itlb_m && !cur_itlb_p && !cur_ierr &&
                       !ibp_hit && is_defined_insn && !any_prot_fault &&
                       !(exec_need_dtlb && (!eff_mmu_hit || eff_mmu_prot)) &&
                       !data_unaligned_fault && !(is_any_ls && ls_ce && !cfg_q[CFG_CP_BIT]);
  assign fpu_start   = exec_commit && op_is_fpu && !fpu_busy;

  assign tlb_reg_addr = srca_val[6:0];
  assign tlb_we       = exec_commit && (op_d == 8'hBE) && sm_mode;
  assign tlb_wdata    = srcb_raw;

  assign btc_inv_all  = exec_commit && ((op_d == 8'h9F) || ((op_d == 8'h8C) && sm_mode));

  // Branch BTC lookup on taken branch
  logic branch_btc_hit;
  assign btc_lookup_waddr = branch_target[31:2];
  assign btc_lookup_space = {sm_mode, cps_q[CPS_RE_BIT]};
  assign branch_btc_hit   = exec_commit && is_branch_op && branch_taken && btc_hit;

  assign btc_alloc_en    = HAS_BTC && exec_commit && is_branch_op && branch_taken && !btc_hit && !cfg_cd_act_q;
  assign btc_alloc_waddr = branch_target[31:2];
  assign btc_alloc_space = {sm_mode, cps_q[CPS_RE_BIT]};

  assign btc_fill_en     = btc_fill_active_q && if_prim_done && !if_prim_err && !if_prim_itlb_m_q && !if_prim_itlb_p_q;
  assign btc_fill_set    = btc_fill_set_q;
  assign btc_fill_line   = btc_fill_line_q;
  assign btc_fill_widx   = btc_fill_cnt_q;
  assign btc_fill_insn   = i_i;

  // -------------------------------------------------------------------------
  // Output Pins Drive
  // -------------------------------------------------------------------------
  always_comb begin
    a_o        = 32'd0;
    bus_oe_o   = rst_n && test_n_i && !bgrt_q;
    stat_oe_o  = test_n_i;
    d_out_o    = d_prim_wdata_q;
    d_oe_o     = test_n_i && !bgrt_q && d_prim_v_q &&
                 (!d_prim_is_load_q || d_prim_loadset_wr_q) && !d_store_bus_hold_q;

    ireq_n_o   = 1'b1;
    ireqt_o    = cps_q[CPS_RE_BIT];
    pia_n_o    = 1'b1;
    ibreq_n_o  = 1'b1;

    dreq_n_o   = 1'b1;
    dreqt_o    = 2'b00;
    opt_o      = 3'b000;
    pda_n_o    = 1'b1;
    rw_n_o     = 1'b1;
    dbreq_n_o  = 1'b1;

    bgrt_n_o   = !bgrt_q;
    binv_n_o   = !binv_pulse_q;
    lock_n_o   = !(cps_q[CPS_LK_BIT] || (d_prim_v_q && d_prim_is_lock_q));
    mpgm_o     = 2'b00;
    sup_us_n_o = cps_q[CPS_SM_BIT];
    stat_o     = stat_q;

    if (!bgrt_q) begin
      if (d_prim_v_q && d_prim_addr_held_q && !d_prim_burst_est_q) begin
        dreq_n_o   = 1'b0;
        a_o        = d_prim_pa_q;
        dreqt_o    = d_prim_dreqt_q;
        opt_o      = d_prim_opt_q;
        rw_n_o     = d_prim_is_load_q && !d_prim_loadset_wr_q;
        mpgm_o     = HAS_MMU ? d_prim_pgm_q : 2'b00;
        sup_us_n_o = d_prim_sup_q;
        if (d_prim_is_mult_q && (d_prim_cr_q != 8'd0) && (d_prim_pa_q[9:2] != 8'hFF)) begin
          dbreq_n_o = 1'b0;
        end
      end else if (d_pipe_v_q && !d_prim_addr_held_q) begin
        pda_n_o    = 1'b0;
        a_o        = d_pipe_pa_q;
        dreqt_o    = d_pipe_dreqt_q;
        opt_o      = d_pipe_opt_q;
        rw_n_o     = d_pipe_is_load_q;
        mpgm_o     = HAS_MMU ? d_pipe_pgm_q : 2'b00;
        sup_us_n_o = d_pipe_sup_q;
      end else if (if_prim_v_q && if_prim_addr_held_q && !if_burst_est_q) begin
        ireq_n_o   = 1'b0;
        a_o        = if_prim_pa_q;
        ireqt_o    = if_prim_re_q;
        rw_n_o     = 1'b1;
        mpgm_o     = HAS_MMU ? if_prim_pgm_q : 2'b00;
        sup_us_n_o = if_prim_sup_q;
        ibreq_n_o  = !(if_prim_va_q[9:2] != 8'hFF);
      end else if (if_pipe_v_q && !if_prim_addr_held_q) begin
        pia_n_o    = 1'b0;
        a_o        = if_pipe_pa_q;
        ireqt_o    = if_pipe_re_q;
        rw_n_o     = 1'b1;
        mpgm_o     = HAS_MMU ? if_pipe_pgm_q : 2'b00;
        sup_us_n_o = if_pipe_sup_q;
      end

      if (if_burst_est_q && !if_burst_susp_q && ipb_has_room) begin
        ibreq_n_o = 1'b0;
      end
      if (d_prim_v_q && d_prim_burst_est_q && (d_prim_cr_q != 8'd0)) begin
        dbreq_n_o = 1'b0;
      end
    end

    mserr_n_o = !(ms_chk_en_i && rst_n && !bgrt_q && (a_o != ms_chk_a_i));
  end

  // -------------------------------------------------------------------------
  // Main Sequential Logic
  // -------------------------------------------------------------------------
  always_ff @(posedge clk or negedge rst_n) begin
    logic        take_trap_now;
    logic [7:0]  trap_vec_now;
    logic        trap_use_curr_pc1;
    logic        trap_set_exop;
    logic [7:0]  trap_exop_val;
    logic        trap_set_ips;

    logic        ipb_push_en;
    logic        ipb_pop_en;
    logic        ipb_flush_all;
    logic        ipb_keep_one;
    logic        btc_push_en;
    logic [1:0]  btc_n_push;
    logic [31:0] btc_tgt_base;

    logic [31:0] ld_word;
    logic [7:0]  next_reg;
    logic [31:0] next_va, next_pa;
    logic [31:0] nxt_bva;
    logic [31:0] nxt_fetch;
    logic [31:0] s_wdata;
    logic [31:0] sr_rval;
    logic [31:0] ret_addr;
    logic [31:0] dec_val;
    logic [2:0]  rem_cnt;
    logic [31:0] eff_pa;
    logic        eff_io;
    logic [1:0]  eff_pgm;
    logic [31:0] aligned_wdata;
    logic [31:0] v_tgt;
    logic [1:0]  new_h;

    if (!rst_n) begin
      sp_q <= 32'd0;
      for (int i = 0; i < 64; i++)  gpr_global_q[i] <= 32'd0;
      for (int i = 0; i < 128; i++) gpr_local_q[i]  <= 32'd0;

      vab_q            <= 32'd0;
      ops_q            <= 16'd0;
      cps_q            <= CPS_RESET_VAL[15:0];
      cfg_q            <= 6'b000001;
      cfg_cd_act_q     <= 1'b1;
      cha_q            <= 32'd0;
      chd_q            <= 32'd0;
      chc_q            <= 32'd0;
      rbp_q            <= 16'd0;
      tmc_q            <= 24'd0;
      tmr_q            <= 27'd0;
      spr_pc0_q        <= 32'd0;
      spr_pc1_q        <= 32'd0;
      spr_pc2_q        <= 32'd0;
      mmuc_q           <= 10'd0;
      mmuc_ps_pend_q   <= 2'd0;
      mmuc_ps_pend_v_q <= 1'b0;
      lru_q            <= 7'd0;

      ipc_q  <= 8'd0;
      ipa_q  <= 8'd0;
      ipb_q  <= 8'd0;
      q_q    <= 32'd0;
      sr_q   <= 12'd0;
      fpe_q  <= 9'd0;
      inte_q <= 2'd0;
      fps_q  <= 14'd0;
      exop_q <= 8'd0;

      pc0_q <= 32'h0000_0004;
      pc1_q <= 32'h0000_0000;
      pc2_q <= 32'h0000_0000;
      stat_q <= STAT_HALT_STEP;
      halted_q <= 1'b0;
      halted_from_rst_q <= 1'b0;
      step_arm_q <= 1'b1;
      cntl_sync1_q <= 2'b11;
      cntl_sync2_q <= 2'b11;
      warn_prev_q  <= 1'b1;
      warn_lat_q   <= 1'b0;
      intr_sync_q  <= 4'hF;
      trap_sync_q  <= 2'b11;
      reset_exit_done_q <= 1'b0;
      reset_delay_q     <= 2'd2;

      for (int i = 0; i < 4; i++) begin
        ipb_insn_q[i]   <= 32'd0;
        ipb_pc_q[i]     <= 32'd0;
        ipb_ierr_q[i]   <= 1'b0;
        ipb_itlb_m_q[i] <= 1'b0;
        ipb_itlb_p_q[i] <= 1'b0;
      end
      ipb_head_q <= 2'd0;
      ipb_tail_q <= 2'd0;
      ipb_cnt_q  <= 3'd0;

      fetch_va_q         <= 32'd0;
      delay_redir_pend_q <= 1'b0;
      delay_redir_tgt_q  <= 32'd0;

      if_prim_v_q          <= 1'b0;
      if_prim_va_q         <= 32'd0;
      if_prim_pa_q         <= 32'd0;
      if_prim_re_q         <= 1'b1;
      if_prim_pgm_q        <= 2'd0;
      if_prim_sup_q        <= 1'b1;
      if_prim_itlb_m_q     <= 1'b0;
      if_prim_itlb_p_q     <= 1'b0;
      if_prim_addr_held_q  <= 1'b0;

      if_pipe_v_q          <= 1'b0;
      if_pipe_va_q         <= 32'd0;
      if_pipe_pa_q         <= 32'd0;
      if_pipe_re_q         <= 1'b1;
      if_pipe_pgm_q        <= 2'd0;
      if_pipe_sup_q        <= 1'b1;
      if_pipe_itlb_m_q     <= 1'b0;
      if_pipe_itlb_p_q     <= 1'b0;

      if_burst_est_q       <= 1'b0;
      if_burst_susp_q      <= 1'b0;
      if_burst_react_q     <= 1'b0;
      btc_fill_active_q    <= 1'b0;
      btc_fill_set_q       <= 1'b0;
      btc_fill_line_q      <= 5'd0;
      rsn_q                <= 8'd0;
      rma0_q               <= 32'd0;
      rmc0_q               <= 32'd0;
      rma1_q               <= 32'd0;
      rmc1_q               <= 32'd0;
      spc0_q               <= 32'd0;
      spc1_q               <= 32'd0;
      spc2_q               <= 32'd0;
      iba0_q               <= 32'd0;
      ibc0_q               <= 32'd0;
      iba1_q               <= 32'd0;
      ibc1_q               <= 32'd0;
      cc_acc_q             <= 32'd0;
      fpu_wait_q           <= 1'b0;
      fpu_dest_rc_q        <= 8'd0;
      fpu_op_q             <= 8'd0;
      fpu_writes_gpr_q     <= 1'b0;
      btc_fill_cnt_q       <= 2'd0;

      d_prim_v_q           <= 1'b0;
      d_prim_is_load_q     <= 1'b0;
      d_prim_is_loadset_q  <= 1'b0;
      d_prim_loadset_wr_q  <= 1'b0;
      d_prim_is_lock_q     <= 1'b0;
      d_prim_is_mult_q     <= 1'b0;
      d_prim_ce_q          <= 1'b0;
      d_prim_sb_q          <= 1'b0;
      d_prim_opt_q         <= 3'd0;
      d_prim_dreqt_q       <= 2'd0;
      d_prim_pgm_q         <= 2'd0;
      d_prim_sup_q         <= 1'b1;
      d_prim_va_q          <= 32'd0;
      d_prim_pa_q          <= 32'd0;
      d_prim_wdata_q       <= 32'd0;
      d_prim_reg_q         <= 8'd0;
      d_prim_cr_q          <= 8'd0;
      d_prim_is_vec_q      <= 1'b0;
      d_prim_burst_est_q   <= 1'b0;
      d_prim_addr_held_q   <= 1'b0;

      d_pipe_v_q           <= 1'b0;
      d_pipe_is_load_q     <= 1'b0;
      d_pipe_is_lock_q     <= 1'b0;
      d_pipe_ce_q          <= 1'b0;
      d_pipe_sb_q          <= 1'b0;
      d_pipe_opt_q         <= 3'd0;
      d_pipe_dreqt_q       <= 2'd0;
      d_pipe_pgm_q         <= 2'd0;
      d_pipe_sup_q         <= 1'b1;
      d_pipe_va_q          <= 32'd0;
      d_pipe_pa_q          <= 32'd0;
      d_pipe_wdata_q       <= 32'd0;
      d_pipe_reg_q         <= 8'd0;

      d_store_bus_hold_q   <= 1'b0;

      vec_fetch_wait_q     <= 1'b0;
      vec_fetch_pend_q     <= 1'b0;
      vec_fetch_addr_q     <= 32'd0;
      d_access_trap_q      <= 1'b0;
      d_access_trap_ce_q   <= 1'b0;

      bgrt_q               <= 1'b0;
      binv_pulse_q         <= 1'b0;
    end else begin
      cntl_sync1_q <= cntl_i;
      cntl_sync2_q <= cntl_sync1_q;
      intr_sync_q  <= intr_n_i;
      trap_sync_q  <= trap_n_i;
      warn_prev_q  <= warn_n_i;
      if (warn_prev_q && !warn_n_i) warn_lat_q <= 1'b1;

      cps_q[CPS_IP_BIT] <= (intr_sync_q != 4'hF);

      if (mmuc_ps_pend_v_q) begin
        mmuc_q[9:8]      <= mmuc_ps_pend_q;
        mmuc_ps_pend_v_q <= 1'b0;
      end

      binv_pulse_q       <= 1'b0;
      d_store_bus_hold_q <= 1'b0;

      ipb_push_en   = 1'b0;
      ipb_pop_en    = 1'b0;
      ipb_flush_all = 1'b0;
      ipb_keep_one  = 1'b0;
      btc_push_en   = 1'b0;
      btc_n_push    = 2'd0;
      btc_tgt_base  = 32'd0;

      take_trap_now     = 1'b0;
      trap_vec_now      = 8'd0;
      trap_use_curr_pc1 = 1'b0;
      trap_set_exop     = 1'b0;
      trap_exop_val     = op_d;
      trap_set_ips      = 1'b0;

      if (!reset_exit_done_q) begin
        if (reset_delay_q != 2'd0) begin
          reset_delay_q <= reset_delay_q - 2'd1;
        end else begin
          reset_exit_done_q <= 1'b1;
          fetch_va_q        <= 32'h0000_0000;
          if (cntl_sync2_q == 2'b10) begin
            halted_from_rst_q <= 1'b1;
            stat_q            <= STAT_HALT_STEP;
          end else if (cntl_sync2_q == 2'b01) begin
            step_arm_q <= 1'b0;
            stat_q     <= STAT_HALT_STEP;
          end
        end
      end else begin
        if (cntl_sync2_q == 2'b01) begin
          step_arm_q <= 1'b1;
        end

        if (!halted_q && !mode_halt_req && !mode_step_req) begin
          if (tmc_q == 24'd0) begin
            tmc_q <= tmr_q[23:0];
            if (tmr_q[25]) tmr_q[26] <= 1'b1;
            tmr_q[25] <= 1'b1;
          end else begin
            tmc_q <= tmc_q - 24'd1;
          end
        end

        // Arbitration
        if (!bgrt_q) begin
          if (arb_grant_now) begin
            bgrt_q          <= 1'b1;
            binv_pulse_q    <= 1'b1;
            if_burst_est_q  <= 1'b0;
            if_burst_susp_q <= 1'b0;
          end
        end else if (breq_n_i) begin
          bgrt_q       <= 1'b0;
          binv_pulse_q <= 1'b1;
        end

        // WARN trap (Priority 1)
        if (warn_lat_q) begin
          warn_lat_q <= 1'b0;
          ops_q      <= cps_q;
          cps_q      <= CPS_RESET_VAL[15:0];
          pc1_q      <= 32'h0000_0010;
          pc0_q      <= 32'h0000_0014;
          fetch_va_q <= 32'h0000_0010;
          delay_redir_pend_q <= 1'b0;
          halted_q   <= 1'b0;
          stat_q     <= STAT_TRAP;
          ipb_flush_all      = 1'b1;
          if ((if_prim_v_q && !(if_prim_done || if_prim_err)) ||
              if_pipe_v_q || if_burst_est_q || if_burst_susp_q) begin
            binv_pulse_q <= 1'b1;
          end
          if_prim_v_q        <= 1'b0;
          if_pipe_v_q        <= 1'b0;
          if_burst_est_q     <= 1'b0;
          if_burst_susp_q    <= 1'b0;
          btc_fill_active_q  <= 1'b0;
          vec_fetch_wait_q   <= 1'b0;
          vec_fetch_pend_q   <= 1'b0;
          d_prim_v_q         <= 1'b0;
          d_pipe_v_q         <= 1'b0;
        end else begin
          // -----------------------------------------------------------------
          // Data Channel State Machine
          // -----------------------------------------------------------------
          if (d_prim_v_q) begin
            if (d_prim_addr_held_q && !d_prim_burst_est_q && !pen_n_i) begin
              d_prim_addr_held_q <= 1'b0;
            end
            if (d_prim_is_mult_q && d_prim_addr_held_q && !d_prim_burst_est_q &&
                (d_prim_cr_q != 8'd0) && (d_prim_pa_q[9:2] != 8'hFF) && !dback_n_i) begin
              d_prim_burst_est_q <= 1'b1;
              d_prim_addr_held_q <= 1'b0;
            end

            if (d_prim_err) begin
              if (d_prim_is_vec_q) begin
                d_prim_v_q       <= 1'b0;
                vec_fetch_wait_q <= 1'b0;
              end else if (vec_fetch_pend_q) begin
                // Primary data access aborted while a trap vector fetch was queued
                vec_fetch_pend_q    <= 1'b0;
                d_prim_v_q          <= 1'b1;
                d_prim_is_load_q    <= 1'b1;
                d_prim_is_loadset_q <= 1'b0;
                d_prim_loadset_wr_q <= 1'b0;
                d_prim_is_lock_q    <= 1'b0;
                d_prim_is_mult_q    <= 1'b0;
                d_prim_ce_q         <= 1'b0;
                d_prim_sb_q         <= 1'b0;
                d_prim_opt_q        <= 3'b000;
                d_prim_dreqt_q      <= 2'b00;
                d_prim_pgm_q        <= 2'b00;
                d_prim_sup_q        <= 1'b1;
                d_prim_va_q         <= vec_fetch_addr_q;
                d_prim_pa_q         <= vec_fetch_addr_q;
                d_prim_is_vec_q     <= 1'b1;
                d_prim_burst_est_q  <= 1'b0;
                d_prim_addr_held_q  <= 1'b1;
                d_pipe_v_q          <= 1'b0;
              end else begin
                if (!fz_mode) chc_q[10] <= 1'b1;
                d_prim_v_q          <= 1'b0;
                d_pipe_v_q          <= 1'b0;
                d_prim_burst_est_q  <= 1'b0;
                d_access_trap_q     <= 1'b1;
                d_access_trap_ce_q  <= d_prim_ce_q;
              end
            end else if (d_prim_done) begin
              if (d_prim_is_vec_q) begin
                d_prim_v_q        <= 1'b0;
                vec_fetch_wait_q  <= 1'b0;
                cps_q[CPS_RE_BIT] <= d_in_i[1];
                pc1_q             <= {d_in_i[31:2], 2'b00};
                pc0_q             <= {d_in_i[31:2], 2'b00} + 32'd4;
                fetch_va_q        <= {d_in_i[31:2], 2'b00};
                cfg_cd_act_q      <= cfg_q[CFG_CD_BIT];
              end else if (d_prim_is_loadset_q && !d_prim_loadset_wr_q) begin
                ld_word = align_load_word(d_in_i, d_prim_va_q[1:0], d_prim_opt_q,
                                          cfg_q[CFG_DW_BIT], cfg_q[CFG_BO_BIT], d_prim_sb_q);
                if (d_prim_reg_q == 8'd1) sp_q <= ld_word;
                else if (d_prim_reg_q >= 8'd64 && d_prim_reg_q <= 8'd127) gpr_global_q[d_prim_reg_q[5:0]] <= ld_word;
                else if (d_prim_reg_q >= 8'd128) gpr_local_q[d_prim_reg_q[6:0]] <= ld_word;
                d_prim_loadset_wr_q <= 1'b1;
                d_prim_wdata_q      <= 32'hFFFF_FFFF;
                d_prim_addr_held_q  <= 1'b1;
                d_store_bus_hold_q  <= 1'b1;
              end else if (d_prim_is_mult_q && (d_prim_cr_q != 8'd0)) begin
                if (d_prim_is_load_q) begin
                  if (d_prim_reg_q == 8'd1) sp_q <= d_in_i;
                  else if (d_prim_reg_q >= 8'd64 && d_prim_reg_q <= 8'd127) gpr_global_q[d_prim_reg_q[5:0]] <= d_in_i;
                  else if (d_prim_reg_q >= 8'd128) gpr_local_q[d_prim_reg_q[6:0]] <= d_in_i;
                end
                next_reg = (d_prim_reg_q == 8'd127 || d_prim_reg_q == 8'd255) ? 8'd128 : (d_prim_reg_q + 8'd1);
                next_va  = d_prim_va_q + 32'd4;
                next_pa  = d_prim_pa_q + 32'd4;
                d_prim_reg_q <= next_reg;
                d_prim_va_q  <= next_va;
                d_prim_pa_q  <= next_pa;
                d_prim_cr_q  <= d_prim_cr_q - 8'd1;
                if (!fz_mode) begin
                  cha_q        <= next_va;
                  chc_q[23:16] <= d_prim_cr_q - 8'd1;
                  chc_q[9:2]   <= next_reg;
                  if (!d_prim_is_load_q) chd_q <= read_gpr_abs(next_reg);
                end
                if (!d_prim_is_load_q) d_prim_wdata_q <= read_gpr_abs(next_reg);
                if (!d_prim_burst_est_q || dback_n_i || (d_prim_cr_q == 8'd1) || (d_prim_pa_q[9:2] == 8'hFF)) begin
                  d_prim_burst_est_q <= 1'b0;
                  d_prim_addr_held_q <= 1'b1;
                end
              end else begin
                if (d_prim_is_load_q && !d_prim_loadset_wr_q) begin
                  ld_word = d_prim_is_mult_q ? d_in_i :
                            align_load_word(d_in_i, d_prim_va_q[1:0], d_prim_opt_q,
                                            cfg_q[CFG_DW_BIT], cfg_q[CFG_BO_BIT], d_prim_sb_q);
                  if (d_prim_reg_q == 8'd1) sp_q <= ld_word;
                  else if (d_prim_reg_q >= 8'd64 && d_prim_reg_q <= 8'd127) gpr_global_q[d_prim_reg_q[5:0]] <= ld_word;
                  else if (d_prim_reg_q >= 8'd128) gpr_local_q[d_prim_reg_q[6:0]] <= ld_word;
                end
                if (!fz_mode) chc_q[0] <= 1'b0;
                if (vec_fetch_pend_q) begin
                  vec_fetch_pend_q    <= 1'b0;
                  d_prim_v_q          <= 1'b1;
                  d_prim_is_load_q    <= 1'b1;
                  d_prim_is_loadset_q <= 1'b0;
                  d_prim_loadset_wr_q <= 1'b0;
                  d_prim_is_lock_q    <= 1'b0;
                  d_prim_is_mult_q    <= 1'b0;
                  d_prim_ce_q         <= 1'b0;
                  d_prim_sb_q         <= 1'b0;
                  d_prim_opt_q        <= 3'b000;
                  d_prim_dreqt_q      <= 2'b00;
                  d_prim_pgm_q        <= 2'b00;
                  d_prim_sup_q        <= 1'b1;
                  d_prim_va_q         <= vec_fetch_addr_q;
                  d_prim_pa_q         <= vec_fetch_addr_q;
                  d_prim_is_vec_q     <= 1'b1;
                  d_prim_burst_est_q  <= 1'b0;
                  d_prim_addr_held_q  <= 1'b1;
                  d_pipe_v_q          <= 1'b0;
                end else if (d_pipe_v_q) begin
                  d_prim_v_q           <= 1'b1;
                  d_prim_is_load_q     <= d_pipe_is_load_q;
                  d_prim_is_loadset_q  <= 1'b0;
                  d_prim_loadset_wr_q  <= 1'b0;
                  d_prim_is_lock_q     <= d_pipe_is_lock_q;
                  d_prim_is_mult_q     <= 1'b0;
                  d_prim_ce_q          <= d_pipe_ce_q;
                  d_prim_sb_q          <= d_pipe_sb_q;
                  d_prim_opt_q         <= d_pipe_opt_q;
                  d_prim_dreqt_q       <= d_pipe_dreqt_q;
                  d_prim_pgm_q         <= d_pipe_pgm_q;
                  d_prim_sup_q         <= d_pipe_sup_q;
                  d_prim_va_q          <= d_pipe_va_q;
                  d_prim_pa_q          <= d_pipe_pa_q;
                  d_prim_wdata_q       <= d_pipe_wdata_q;
                  d_prim_reg_q         <= d_pipe_reg_q;
                  d_prim_cr_q          <= 8'd0;
                  d_prim_is_vec_q      <= 1'b0;
                  d_prim_burst_est_q   <= 1'b0;
                  d_prim_addr_held_q   <= 1'b1;
                  d_pipe_v_q           <= 1'b0;
                  if (d_prim_is_load_q && !d_pipe_is_load_q) d_store_bus_hold_q <= 1'b1;
                end else begin
                  d_prim_v_q         <= 1'b0;
                  d_prim_burst_est_q <= 1'b0;
                  d_prim_addr_held_q <= 1'b0;
                end
              end
            end
          end

          // -----------------------------------------------------------------
          // Instruction Channel + IPB Push
          // -----------------------------------------------------------------
          if (if_burst_react_q) if_burst_react_q <= 1'b0;

          if (if_prim_v_q) begin
            if (if_prim_addr_held_q && !if_burst_est_q && !pen_n_i && !d_want_abus) begin
              if_prim_addr_held_q <= 1'b0;
            end
            if (if_prim_addr_held_q && !if_burst_est_q && !d_want_abus &&
                (if_prim_va_q[9:2] != 8'hFF) && !iback_n_i) begin
              if_burst_est_q      <= 1'b1;
              if_prim_addr_held_q <= 1'b0;
            end

            if (if_prim_done || if_prim_err) begin
              if (ipb_cnt_q < 3'd4) begin
                ipb_push_en = 1'b1;
              end
              if (btc_fill_active_q) begin
                if (btc_fill_cnt_q == 2'd3 || if_prim_err || if_prim_itlb_m_q || if_prim_itlb_p_q) begin
                  btc_fill_active_q <= 1'b0;
                end else begin
                  btc_fill_cnt_q <= btc_fill_cnt_q + 2'd1;
                end
              end

              if (if_burst_est_q) begin
                nxt_bva = if_prim_va_q + 32'd4;
                if (!delay_redir_pend_q && !if_prim_err) begin
                  fetch_va_q <= nxt_bva;
                end
                if ((if_prim_va_q[9:2] == 8'hFF) || if_prim_err || (ipb_has_room && iback_n_i)) begin
                  if_burst_est_q      <= 1'b0;
                  if_burst_susp_q     <= 1'b0;
                  if_prim_v_q         <= 1'b0;
                  if_prim_addr_held_q <= 1'b0;
                end else if (!ipb_has_room) begin
                  if_burst_susp_q <= 1'b1;
                  if_prim_v_q     <= 1'b0;
                end else begin
                  if_prim_va_q <= nxt_bva;
                  if_prim_pa_q <= if_prim_pa_q + 32'd4;
                end
              end else if (if_pipe_v_q) begin
                if_prim_v_q         <= 1'b1;
                if_prim_va_q        <= if_pipe_va_q;
                if_prim_pa_q        <= if_pipe_pa_q;
                if_prim_re_q        <= if_pipe_re_q;
                if_prim_pgm_q       <= if_pipe_pgm_q;
                if_prim_sup_q       <= if_pipe_sup_q;
                if_prim_itlb_m_q    <= if_pipe_itlb_m_q;
                if_prim_itlb_p_q    <= if_pipe_itlb_p_q;
                if_prim_addr_held_q <= 1'b1;
                if_pipe_v_q         <= 1'b0;
              end else begin
                if_prim_v_q         <= 1'b0;
                if_prim_addr_held_q <= 1'b0;
              end
            end
          end else if (!bgrt_q && !arb_grant_now && if_burst_est_q && if_burst_susp_q && ipb_has_room) begin
            if_burst_susp_q  <= 1'b0;
            if_burst_react_q <= 1'b1;
            if_prim_v_q      <= 1'b1;
            if_prim_va_q     <= if_prim_va_q + 32'd4;
            if_prim_pa_q     <= if_prim_pa_q + 32'd4;
            if (!delay_redir_pend_q) begin
              fetch_va_q     <= if_prim_va_q + 32'd8;
            end
          end

          if (!d_want_abus && if_can_issue && !(if_prim_v_q && !if_prim_done && !if_prim_err && pen_n_i)) begin
            nxt_fetch = delay_redir_pend_q ? delay_redir_tgt_q : (fetch_va_q + 32'd4);
            if (!if_prim_v_q || if_prim_finishing_now) begin
              if_prim_v_q         <= 1'b1;
              if_prim_va_q        <= fetch_va_q;
              if_prim_pa_q        <= (if_need_itlb && eff_mmu_hit) ? eff_mmu_paddr : fetch_va_q;
              if_prim_re_q        <= cps_q[CPS_RE_BIT];
              if_prim_pgm_q       <= (if_need_itlb && eff_mmu_hit) ? eff_mmu_pgm : 2'b00;
              if_prim_sup_q       <= sm_mode;
              if_prim_itlb_m_q    <= if_need_itlb && !eff_mmu_hit;
              if_prim_itlb_p_q    <= if_need_itlb && eff_mmu_hit && eff_mmu_prot;
              if_prim_addr_held_q <= 1'b1;
              fetch_va_q          <= nxt_fetch;
              delay_redir_pend_q  <= 1'b0;
            end else if (!if_pipe_v_q && !if_prim_addr_held_q) begin
              if_pipe_v_q        <= 1'b1;
              if_pipe_va_q       <= fetch_va_q;
              if_pipe_pa_q       <= (if_need_itlb && eff_mmu_hit) ? eff_mmu_paddr : fetch_va_q;
              if_pipe_re_q       <= cps_q[CPS_RE_BIT];
              if_pipe_pgm_q      <= (if_need_itlb && eff_mmu_hit) ? eff_mmu_pgm : 2'b00;
              if_pipe_sup_q      <= sm_mode;
              if_pipe_itlb_m_q   <= if_need_itlb && !eff_mmu_hit;
              if_pipe_itlb_p_q   <= if_need_itlb && eff_mmu_hit && eff_mmu_prot;
              fetch_va_q         <= nxt_fetch;
              delay_redir_pend_q <= 1'b0;
            end
          end

          // -----------------------------------------------------------------
          // Execution Stage
          // -----------------------------------------------------------------
          if (fpu_wait_q) begin
            stat_q <= STAT_PIPE_HOLD;
            if (fpu_done) begin
              fpu_wait_q <= 1'b0;
              fps_q[4:0] <= fps_q[4:0] | fpu_flags;
              if (fpu_writes_gpr_q) begin
                if (fpu_is_dp_res) begin
                  logic [7:0] rc_hi, rc_lo;
                  rc_hi = fpu_dest_rc_q;
                  rc_lo = fpu_dest_rc_q + 8'd1;
                  if (rc_hi == 8'd1) sp_q <= fpu_res[63:32];
                  else if (rc_hi >= 8'd64 && rc_hi <= 8'd127) gpr_global_q[rc_hi[5:0]] <= fpu_res[63:32];
                  else if (rc_hi >= 8'd128) gpr_local_q[rc_hi[6:0]] <= fpu_res[63:32];
                  if (rc_lo == 8'd1) sp_q <= fpu_res[31:0];
                  else if (rc_lo >= 8'd64 && rc_lo <= 8'd127) gpr_global_q[rc_lo[5:0]] <= fpu_res[31:0];
                  else if (rc_lo >= 8'd128) gpr_local_q[rc_lo[6:0]] <= fpu_res[31:0];
                end else begin
                  if (fpu_dest_rc_q == 8'd1) sp_q <= fpu_res[31:0];
                  else if (fpu_dest_rc_q == 8'd2) cc_acc_q <= {cc_acc_q[30:0], fpu_res[31]};
                  else if (fpu_dest_rc_q == 8'd3) cc_acc_q <= fpu_res[31:0];
                  else if (fpu_dest_rc_q >= 8'd64 && fpu_dest_rc_q <= 8'd127) gpr_global_q[fpu_dest_rc_q[5:0]] <= fpu_res[31:0];
                  else if (fpu_dest_rc_q >= 8'd128) gpr_local_q[fpu_dest_rc_q[6:0]] <= fpu_res[31:0];
                end
              end
              if (|(fpu_flags & fpe_q[6:2]) && !da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = 8'd22;
                trap_use_curr_pc1 = 1'b1;
                trap_set_exop     = 1'b1;
                trap_exop_val     = fpu_op_q;
              end
            end
          end else if (vec_fetch_wait_q) begin
            stat_q <= STAT_TRAP;
          end else if ((halted_q && !in_load_test_mode) || mode_halt_req || (mode_step_req && !step_arm_q)) begin
            stat_q <= STAT_HALT_STEP;
          end else if (d_access_trap_q) begin
            d_access_trap_q   <= 1'b0;
            take_trap_now     = 1'b1;
            trap_vec_now      = d_access_trap_ce_q ? VEC_COPROC_EXCEPTION : VEC_DATA_ACCESS_EXC;
            trap_use_curr_pc1 = 1'b1;
          end else if (async_event_hit && !d_prim_v_q) begin
            take_trap_now     = 1'b1;
            trap_vec_now      = async_event_vec;
            trap_use_curr_pc1 = 1'b1;
          end else if (cps_q[CPS_WM_BIT]) begin
            stat_q <= STAT_WAIT_MODE;
          end else if (!insn_avail || load_dep_stall || ls_chan_stall) begin
            stat_q <= STAT_PIPE_HOLD;
          end else begin
            if (!in_load_test_mode) begin
              ipb_pop_en = 1'b1;
            end
            if (mode_step_req) step_arm_q <= 1'b0;

            if (cur_itlb_m) begin
              if (!da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = sm_mode ? VEC_SUP_ITLB_MISS : VEC_USER_ITLB_MISS;
                trap_use_curr_pc1 = 1'b1;
                lru_q             <= mmu_lru_miss_val;
              end
            end else if (cur_itlb_p) begin
              if (!da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = VEC_ITLB_PROT_VIOL;
                trap_use_curr_pc1 = 1'b1;
              end
            end else if (cur_ierr) begin
              take_trap_now     = 1'b1;
              trap_vec_now      = VEC_INST_ACCESS_EXC;
              trap_use_curr_pc1 = 1'b1;
            end else if (ibp_hit) begin
              if (!da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = VEC_TRACE;
                trap_use_curr_pc1 = 1'b1;
              end else begin
                rsn_q  <= VEC_TRACE;
                spc0_q <= pc0_q; spc1_q <= pc1_q; spc2_q <= pc2_q;
                pc1_q  <= 32'h0000_0010; pc0_q <= 32'h0000_0014; fetch_va_q <= 32'h0000_0010;
                cps_q[CPS_RE_BIT] <= 1'b1; cps_q[CPS_SM_BIT] <= 1'b1;
                ipb_flush_all      = 1'b1;
                if_prim_v_q        <= 1'b0;
                if_pipe_v_q        <= 1'b0;
                if_burst_est_q     <= 1'b0;
                if_burst_susp_q    <= 1'b0;
                btc_fill_active_q  <= 1'b0;
                delay_redir_pend_q <= 1'b0;
              end
            end else if (!is_defined_insn) begin
              if (!da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = VEC_ILLEGAL_OPCODE;
                trap_use_curr_pc1 = 1'b1;
                trap_set_exop     = 1'b1;
              end
            end else if (any_prot_fault) begin
              if (!da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = VEC_PROTECTION_VIOL;
                trap_use_curr_pc1 = 1'b1;
              end
            end else if (exec_need_dtlb && !eff_mmu_hit) begin
              if (!fz_mode) begin
                cha_q <= srcb_val;
                if (is_store_op) chd_q <= srca_val;
                chc_q <= {rc_f_d, (is_mult_ls ? chc_q[23:16] : 8'd0),
                          is_load_op, is_mult_ls, is_loadset_op, is_lock_op,
                          2'b00, abs_ra, 1'b0, 1'b1};
              end
              lru_q <= mmu_lru_miss_val;
              if (!da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = sm_mode ? VEC_SUP_DTLB_MISS : VEC_USER_DTLB_MISS;
                trap_use_curr_pc1 = 1'b0;
              end
            end else if (exec_need_dtlb && eff_mmu_prot) begin
              if (!fz_mode) begin
                cha_q <= srcb_val;
                if (is_store_op) chd_q <= srca_val;
                chc_q <= {rc_f_d, (is_mult_ls ? chc_q[23:16] : 8'd0),
                          is_load_op, is_mult_ls, is_loadset_op, is_lock_op,
                          2'b00, abs_ra, 1'b0, 1'b1};
              end
              if (!da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = VEC_DTLB_PROT_VIOL;
                trap_use_curr_pc1 = 1'b0;
              end
            end else if (data_unaligned_fault) begin
              if (!fz_mode) begin
                cha_q <= srcb_val;
                if (is_store_op) chd_q <= srca_val;
                chc_q <= {rc_f_d, chc_q[23:16], is_load_op, 1'b0, is_loadset_op, is_lock_op,
                          2'b00, abs_ra, 1'b0, 1'b1};
              end
              if (!da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = VEC_UNALIGNED_ACCESS;
                trap_use_curr_pc1 = 1'b0;
              end
            end else if (is_any_ls && ls_ce && !cfg_q[CFG_CP_BIT]) begin
              if (!da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = VEC_COPROC_NOT_PRESENT;
                trap_use_curr_pc1 = 1'b0;
              end
            end else begin
              stat_q <= in_load_test_mode ? STAT_LOAD_TEST : STAT_EXEC;

              // Advance PCs (unless redirected below by branch / IRET / trap)
              pc2_q <= cur_pc;
              pc1_q <= pc0_q;
              pc0_q <= (is_branch_op && branch_taken) ? branch_target : (pc0_q + 32'd4);
              if (!fz_mode) begin
                spr_pc2_q <= cur_pc;
                spr_pc1_q <= pc0_q;
                spr_pc0_q <= (is_branch_op && branch_taken) ? branch_target : (pc0_q + 32'd4);
              end

              if (cps_q[CPS_TE_BIT] && op_d != 8'h88 && op_d != 8'h8C) begin
                cps_q[CPS_TP_BIT] <= 1'b1;
              end

              if (alu_we_rc) begin
                if (abs_rc == 8'd1) sp_q <= alu_res;
                else if (abs_rc == 8'd2) cc_acc_q <= {cc_acc_q[30:0], alu_res[31]};
                else if (abs_rc == 8'd3) cc_acc_q <= alu_res;
                else if (abs_rc >= 8'd64 && abs_rc <= 8'd127) gpr_global_q[abs_rc[5:0]] <= alu_res;
                else if (abs_rc >= 8'd128) gpr_local_q[abs_rc[6:0]] <= alu_res;
              end
              if (op_is_fpu) begin
                if (fpu_done) begin
                  fps_q[4:0] <= fps_q[4:0] | fpu_flags;
                  if (fpu_writes_gpr) begin
                    if (fpu_is_dp_res) begin
                      logic [7:0] rc_hi, rc_lo;
                      rc_hi = abs_rc; rc_lo = abs_rc + 8'd1;
                      if (rc_hi == 8'd1) sp_q <= fpu_res[63:32];
                      else if (rc_hi >= 8'd64 && rc_hi <= 8'd127) gpr_global_q[rc_hi[5:0]] <= fpu_res[63:32];
                      else if (rc_hi >= 8'd128) gpr_local_q[rc_hi[6:0]] <= fpu_res[63:32];
                      if (rc_lo == 8'd1) sp_q <= fpu_res[31:0];
                      else if (rc_lo >= 8'd64 && rc_lo <= 8'd127) gpr_global_q[rc_lo[5:0]] <= fpu_res[31:0];
                      else if (rc_lo >= 8'd128) gpr_local_q[rc_lo[6:0]] <= fpu_res[31:0];
                    end else begin
                      if (abs_rc == 8'd1) sp_q <= fpu_res[31:0];
                      else if (abs_rc == 8'd2) cc_acc_q <= {cc_acc_q[30:0], fpu_res[31]};
                      else if (abs_rc == 8'd3) cc_acc_q <= fpu_res[31:0];
                      else if (abs_rc >= 8'd64 && abs_rc <= 8'd127) gpr_global_q[abs_rc[5:0]] <= fpu_res[31:0];
                      else if (abs_rc >= 8'd128) gpr_local_q[abs_rc[6:0]] <= fpu_res[31:0];
                    end
                  end
                  if (|(fpu_flags & fpe_q[6:2]) && !da_mode) begin
                    take_trap_now     = 1'b1;
                    trap_vec_now      = 8'd22;
                    trap_use_curr_pc1 = 1'b0;
                    trap_set_exop     = 1'b1;
                  end
                end else begin
                  fpu_wait_q       <= 1'b1;
                  fpu_dest_rc_q    <= abs_rc;
                  fpu_op_q         <= op_d;
                  fpu_writes_gpr_q <= fpu_writes_gpr;
                end
              end
              if (alu_we_ra) begin
                if (abs_ra == 8'd1) sp_q <= alu_res;
                else if (abs_ra >= 8'd64 && abs_ra <= 8'd127) gpr_global_q[abs_ra[5:0]] <= alu_res;
                else if (abs_ra >= 8'd128) gpr_local_q[abs_ra[6:0]] <= alu_res;
              end
              if (alu_we_q) q_q <= alu_q_next;
              if (!fz_mode) begin
                if (alu_sr_vncz) sr_q[10:7] <= alu_sr_next[10:7];
                if (alu_sr_nz)   sr_q[9:8]  <= alu_sr_next[9:8];
                if (alu_sr_div0) begin
                  sr_q[11] <= alu_sr_next[11];
                  sr_q[9]  <= alu_sr_next[9];
                end
                if (alu_sr_div)  sr_q[11:7] <= alu_sr_next[11:7];
              end

              if (alu_trap_oor && !da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = VEC_OUT_OF_RANGE;
                trap_use_curr_pc1 = 1'b0;
                trap_set_exop     = 1'b1;
              end else if (alu_trap_assert && !da_mode) begin
                take_trap_now     = 1'b1;
                trap_vec_now      = alu_assert_vec;
                trap_use_curr_pc1 = 1'b0;
                trap_set_exop     = 1'b1;
              end

              case (op_d)
                8'h04, 8'hCE: begin
                  s_wdata = (op_d == 8'h04) ? {16'd0, imm16_d} : srcb_raw;
                  case (ra_f_d)
                    SPR_VAB:  vab_q  <= {s_wdata[31:16], 16'd0};
                    SPR_OPS:  ops_q  <= s_wdata[15:0];
                    SPR_CPS:  cps_q  <= s_wdata[15:0];
                    SPR_CFG:  cfg_q  <= s_wdata[5:0];
                    SPR_CHA:  cha_q  <= s_wdata;
                    SPR_CHD:  chd_q  <= s_wdata;
                    SPR_CHC:  chc_q  <= s_wdata;
                    SPR_RBP:  rbp_q  <= s_wdata[15:0];
                    SPR_TMC:  tmc_q  <= s_wdata[23:0];
                    SPR_TMR:  tmr_q  <= s_wdata[26:0];
                    SPR_PC0:  spr_pc0_q <= {s_wdata[31:2], 2'b00};
                    SPR_PC1:  spr_pc1_q <= {s_wdata[31:2], 2'b00};
                    SPR_PC2:  spr_pc2_q <= {s_wdata[31:2], 2'b00};
                    SPR_MMUC: begin
                      mmuc_q[7:0] <= s_wdata[7:0];
                      if (s_wdata[9:8] != mmuc_q[9:8]) begin
                        mmuc_ps_pend_q   <= s_wdata[9:8];
                        mmuc_ps_pend_v_q <= 1'b1;
                      end
                    end
                    SPR_LRU:  lru_q  <= {s_wdata[6:1], 1'b0};
                    8'd15:    rsn_q  <= s_wdata[7:0];
                    8'd16:    rma0_q <= s_wdata;
                    8'd17:    rmc0_q <= s_wdata;
                    8'd18:    rma1_q <= s_wdata;
                    8'd19:    rmc1_q <= s_wdata;
                    8'd20:    spc0_q <= {s_wdata[31:2], 2'b00};
                    8'd21:    spc1_q <= {s_wdata[31:2], 2'b00};
                    8'd22:    spc2_q <= {s_wdata[31:2], 2'b00};
                    8'd23:    iba0_q <= {s_wdata[31:2], 2'b00};
                    8'd24:    ibc0_q <= s_wdata;
                    8'd25:    iba1_q <= {s_wdata[31:2], 2'b00};
                    8'd26:    ibc1_q <= s_wdata;
                    SPR_IPC:  ipc_q  <= s_wdata[9:2];
                    SPR_IPA:  ipa_q  <= s_wdata[9:2];
                    SPR_IPB:  ipb_q  <= s_wdata[9:2];
                    SPR_Q:    q_q    <= s_wdata;
                    SPR_SR:   sr_q   <= s_wdata[11:0];
                    SPR_BPR:  sr_q[6:5] <= s_wdata[1:0];
                    SPR_FCR:  sr_q[4:0] <= s_wdata[4:0];
                    SPR_MC:   chc_q[23:16] <= s_wdata[7:0];
                    SPR_FPE:  fpe_q  <= s_wdata[8:0];
                    SPR_INTE: inte_q <= s_wdata[1:0];
                    SPR_FPS:  fps_q  <= s_wdata[13:0];
                    SPR_EXOP: exop_q <= s_wdata[7:0];
                    default: ;
                  endcase
                end
                8'hC6: begin
                  sr_rval = read_spr_val(ra_f_d);
                  if (abs_rc == 8'd1) sp_q <= sr_rval;
                  else if (abs_rc >= 8'd64 && abs_rc <= 8'd127) gpr_global_q[abs_rc[5:0]] <= sr_rval;
                  else if (abs_rc >= 8'd128) gpr_local_q[abs_rc[6:0]] <= sr_rval;
                end
                8'hB6: begin
                  if (abs_rc == 8'd1) sp_q <= tlb_rdata;
                  else if (abs_rc >= 8'd64 && abs_rc <= 8'd127) gpr_global_q[abs_rc[5:0]] <= tlb_rdata;
                  else if (abs_rc >= 8'd128) gpr_local_q[abs_rc[6:0]] <= tlb_rdata;
                end
                8'h9E: begin
                  ipc_q <= abs_rc;
                  ipa_q <= abs_ra;
                  ipb_q <= abs_rb;
                end
                8'h89: begin
                  halted_q <= 1'b1;
                  stat_q   <= STAT_HALT_STEP;
                end
                8'h88, 8'h8C: begin
                  cps_q              <= ops_q;
                  pc1_q              <= spr_pc1_q;
                  pc0_q              <= spr_pc0_q;
                  fetch_va_q         <= spr_pc1_q;
                  delay_redir_pend_q <= 1'b0;
                  cfg_cd_act_q       <= cfg_q[CFG_CD_BIT];
                  stat_q             <= STAT_IRET;
                  ipb_flush_all      = 1'b1;
                  if ((if_prim_v_q && !(if_prim_done || if_prim_err)) ||
                      if_pipe_v_q || if_burst_est_q || if_burst_susp_q) begin
                    binv_pulse_q <= 1'b1;
                  end
                  if_prim_v_q        <= 1'b0;
                  if_pipe_v_q        <= 1'b0;
                  if_burst_est_q     <= 1'b0;
                  if_burst_susp_q    <= 1'b0;
                  btc_fill_active_q  <= 1'b0;
                  if (chc_q[0] && !chc_q[1]) begin
                    d_prim_v_q          <= 1'b1;
                    d_prim_is_load_q    <= chc_q[15];
                    d_prim_is_mult_q    <= chc_q[14];
                    d_prim_is_loadset_q <= chc_q[13];
                    d_prim_loadset_wr_q <= 1'b0;
                    d_prim_is_lock_q    <= chc_q[12];
                    d_prim_ce_q         <= chc_q[31];
                    d_prim_sb_q         <= chc_q[28];
                    d_prim_opt_q        <= chc_q[26:24];
                    d_prim_dreqt_q      <= chc_q[31] ? 2'b10 : {1'b0, chc_q[30]};
                    d_prim_pgm_q        <= 2'b00;
                    d_prim_sup_q        <= cps_q[CPS_SM_BIT];
                    d_prim_va_q         <= cha_q;
                    d_prim_pa_q         <= cha_q;
                    d_prim_wdata_q      <= chd_q;
                    d_prim_reg_q        <= chc_q[9:2];
                    d_prim_cr_q         <= chc_q[23:16];
                    d_prim_addr_held_q  <= 1'b1;
                  end
                end
                8'hD7: begin
                  ipa_q <= abs_ra;
                  ipb_q <= abs_rb;
                  if (!da_mode) begin
                    take_trap_now     = 1'b1;
                    trap_vec_now      = rc_f_d;
                    trap_use_curr_pc1 = 1'b0;
                    trap_set_exop     = 1'b1;
                  end
                end
                default: begin
                  if (is_trapping_arith_op(op_d) || is_reserved_emu_op(op_d)) begin
                    if (!da_mode) begin
                      take_trap_now     = 1'b1;
                      trap_vec_now      = {2'b00, op_d[5:0]};
                      trap_use_curr_pc1 = 1'b0;
                      trap_set_exop     = 1'b1;
                      trap_set_ips      = 1'b1;
                    end
                  end
                end
              endcase

              // Taken branch fetch redirection
              if (is_branch_op) begin
                if (op_d == 8'hA8 || op_d == 8'hA9 || op_d == 8'hC8) begin
                  ret_addr = cur_pc + 32'd8;
                  if (abs_ra == 8'd1) sp_q <= ret_addr;
                  else if (abs_ra >= 8'd64 && abs_ra <= 8'd127) gpr_global_q[abs_ra[5:0]] <= ret_addr;
                  else if (abs_ra >= 8'd128) gpr_local_q[abs_ra[6:0]] <= ret_addr;
                end
                if (op_d == 8'hB4 || op_d == 8'hB5) begin
                  dec_val = srca_val - 32'd1;
                  if (abs_ra == 8'd1) sp_q <= dec_val;
                  else if (abs_ra >= 8'd64 && abs_ra <= 8'd127) gpr_global_q[abs_ra[5:0]] <= dec_val;
                  else if (abs_ra >= 8'd128) gpr_local_q[abs_ra[6:0]] <= dec_val;
                end
                if (branch_taken) begin
                  stat_q       <= STAT_NONSEQ;
                  cfg_cd_act_q <= cfg_q[CFG_CD_BIT];
                  if (!in_load_test_mode) begin
                    rem_cnt = (ipb_cnt_q > 3'd0) ? (ipb_cnt_q - 3'd1) : 3'd0;
                    if (rem_cnt != 3'd0 || ipb_push_en) begin
                      // Delay instruction is in IPB (either already or being pushed right now)
                      ipb_keep_one       = 1'b1;
                      if_prim_v_q        <= 1'b0;
                      if_pipe_v_q        <= 1'b0;
                      if_burst_est_q     <= 1'b0;
                      if_burst_susp_q    <= 1'b0;
                      delay_redir_pend_q <= 1'b0;
                      if (branch_btc_hit && btc_hit_valid[0]) begin
                        btc_push_en      = 1'b1;
                        btc_n_push       = (btc_hit_valid[2:0] == 3'b111) ? 2'd3 :
                                           (btc_hit_valid[1:0] == 2'b11)  ? 2'd2 : 2'd1;
                        btc_tgt_base     = branch_target;
                        fetch_va_q       <= branch_target + {28'd0, btc_n_push, 2'b00};
                        btc_fill_active_q <= 1'b0;
                      end else begin
                        fetch_va_q       <= branch_target;
                      end
                      if ((if_prim_v_q && !(if_prim_done || if_prim_err)) ||
                          if_pipe_v_q || if_burst_est_q || if_burst_susp_q) begin
                        binv_pulse_q <= 1'b1;
                      end
                    end else if (if_prim_v_q && (if_prim_va_q == pc0_q) &&
                                 !if_pipe_v_q && !if_burst_est_q && !if_burst_susp_q) begin
                      // Delay slot is currently primary fetch
                      if_pipe_v_q        <= 1'b0;
                      if_burst_est_q     <= 1'b0;
                      if_burst_susp_q    <= 1'b0;
                      fetch_va_q         <= branch_target;
                      delay_redir_pend_q <= 1'b0;
                    end else begin
                      // Neither fetched yet (or pipe/burst must be flushed first): fetch pc0_q then branch_target
                      if ((if_prim_v_q && !(if_prim_done || if_prim_err)) ||
                          if_pipe_v_q || if_burst_est_q || if_burst_susp_q) begin
                        binv_pulse_q <= 1'b1;
                      end
                      if_prim_v_q        <= 1'b0;
                      if_pipe_v_q        <= 1'b0;
                      if_burst_est_q     <= 1'b0;
                      if_burst_susp_q    <= 1'b0;
                      fetch_va_q         <= pc0_q;
                      delay_redir_pend_q <= 1'b1;
                      delay_redir_tgt_q  <= branch_target;
                    end
                    if (branch_btc_hit) begin
                      btc_fill_active_q <= 1'b0;
                    end else if (HAS_BTC && !cfg_cd_act_q) begin
                      btc_fill_active_q <= 1'b1;
                      btc_fill_set_q    <= btc_alloc_set;
                      btc_fill_line_q   <= branch_target[6:2];
                      btc_fill_cnt_q    <= 2'd0;
                    end
                  end
                end
              end

              // Data channel launch
              if (is_any_ls) begin
                eff_pa  = exec_need_dtlb ? eff_mmu_paddr : srcb_val;
                eff_io  = ls_ce ? 1'b0 : (ls_as || (exec_need_dtlb && eff_mmu_io));
                eff_pgm = exec_need_dtlb ? eff_mmu_pgm : 2'b00;
                aligned_wdata = is_mult_ls ? srca_val :
                                align_store_word(srca_val, ls_opt, cfg_q[CFG_DW_BIT]);

                if (ls_ce && ls_sa) begin
                  if (is_store_op) cps_q[CPS_CA_BIT] <= 1'b1;
                  else             cps_q[CPS_CA_BIT] <= 1'b0;
                end
                if (!fz_mode && !ls_ce) begin
                  cha_q <= srcb_val;
                  if (is_store_op) chd_q <= srca_val;
                  chc_q <= {rc_f_d, (is_mult_ls ? chc_q[23:16] : 8'd0),
                            is_load_op, is_mult_ls, is_loadset_op, is_lock_op,
                            2'b00, abs_ra, 1'b0, 1'b1};
                  if (ls_sb) begin
                    sr_q[6:5] <= cfg_q[CFG_DW_BIT] ? {~cfg_q[CFG_BO_BIT], ~cfg_q[CFG_BO_BIT]}
                                                   : srcb_val[1:0];
                  end
                end

                if (!d_prim_v_q || d_prim_finishing_now) begin
                  d_prim_v_q          <= 1'b1;
                  d_prim_is_load_q    <= is_load_op;
                  d_prim_is_loadset_q <= is_loadset_op;
                  d_prim_loadset_wr_q <= 1'b0;
                  d_prim_is_lock_q    <= is_lock_op;
                  d_prim_is_mult_q    <= is_mult_ls;
                  d_prim_ce_q         <= ls_ce;
                  d_prim_sb_q         <= ls_sb;
                  d_prim_opt_q        <= ls_opt;
                  d_prim_dreqt_q      <= ls_ce ? 2'b10 : {1'b0, eff_io};
                  d_prim_pgm_q        <= eff_pgm;
                  d_prim_sup_q        <= sm_mode;
                  d_prim_va_q         <= srcb_val;
                  d_prim_pa_q         <= is_mult_ls ? {eff_pa[31:2], 2'b00} : eff_pa;
                  d_prim_wdata_q      <= aligned_wdata;
                  d_prim_reg_q        <= abs_ra;
                  d_prim_cr_q         <= is_mult_ls ? chc_q[23:16] : 8'd0;
                  d_prim_is_vec_q     <= 1'b0;
                  d_prim_burst_est_q  <= 1'b0;
                  d_prim_addr_held_q  <= 1'b1;
                  if (d_prim_finishing_now && d_prim_is_load_q && !is_load_op) begin
                    d_store_bus_hold_q <= 1'b1;
                  end
                end else if (can_pipeline_ls) begin
                  d_pipe_v_q       <= 1'b1;
                  d_pipe_is_load_q <= is_load_op;
                  d_pipe_is_lock_q <= is_lock_op;
                  d_pipe_ce_q      <= ls_ce;
                  d_pipe_sb_q      <= ls_sb;
                  d_pipe_opt_q     <= ls_opt;
                  d_pipe_dreqt_q   <= ls_ce ? 2'b10 : {1'b0, eff_io};
                  d_pipe_pgm_q     <= eff_pgm;
                  d_pipe_sup_q     <= sm_mode;
                  d_pipe_va_q      <= srcb_val;
                  d_pipe_pa_q      <= eff_pa;
                  d_pipe_wdata_q   <= aligned_wdata;
                  d_pipe_reg_q     <= abs_ra;
                end
              end
            end
          end

          // -----------------------------------------------------------------
          // Common Trap Entry Sequence (Figure 55, p. 1-78)
          // -----------------------------------------------------------------
          if (take_trap_now) begin
            ops_q <= cps_q;
            cps_q <= (cps_q & 16'hC10C) | 16'h0473;
            if (trap_set_exop) exop_q <= trap_exop_val;
            if (trap_set_ips) begin
              ipc_q <= abs_rc;
              ipa_q <= abs_ra;
              ipb_q <= abs_rb;
            end
            if (trap_use_curr_pc1) begin
              spr_pc2_q <= pc2_q;
              spr_pc1_q <= pc1_q;
              spr_pc0_q <= pc0_q;
            end else begin
              spr_pc2_q <= cur_pc;
              spr_pc1_q <= pc0_q;
              spr_pc0_q <= pc0_q + 32'd4;
            end

            stat_q             <= STAT_TRAP;
            ipb_flush_all      = 1'b1;
            if ((if_prim_v_q && !(if_prim_done || if_prim_err)) ||
                if_pipe_v_q || if_burst_est_q || if_burst_susp_q) begin
              binv_pulse_q <= 1'b1;
            end
            if_prim_v_q        <= 1'b0;
            if_pipe_v_q        <= 1'b0;
            if_burst_est_q     <= 1'b0;
            if_burst_susp_q    <= 1'b0;
            btc_fill_active_q  <= 1'b0;
            delay_redir_pend_q <= 1'b0;

            if (cfg_q[CFG_VF_BIT]) begin
              vec_fetch_wait_q <= 1'b1;
              d_pipe_v_q       <= 1'b0;
              if (d_prim_v_q && !(d_prim_done || d_prim_err)) begin
                // Let active primary non-burst access finish (and truncate burst), then fetch vector
                vec_fetch_pend_q   <= 1'b1;
                vec_fetch_addr_q   <= {vab_q[31:16], 6'd0, trap_vec_now, 2'b00};
                if (d_prim_is_mult_q) begin
                  d_prim_cr_q        <= 8'd0;
                  d_prim_burst_est_q <= 1'b0;
                end
              end else begin
                d_prim_v_q          <= 1'b1;
                d_prim_is_load_q    <= 1'b1;
                d_prim_is_loadset_q <= 1'b0;
                d_prim_loadset_wr_q <= 1'b0;
                d_prim_is_lock_q    <= 1'b0;
                d_prim_is_mult_q    <= 1'b0;
                d_prim_ce_q         <= 1'b0;
                d_prim_sb_q         <= 1'b0;
                d_prim_opt_q        <= 3'b000;
                d_prim_dreqt_q      <= 2'b00;
                d_prim_pgm_q        <= 2'b00;
                d_prim_sup_q        <= 1'b1;
                d_prim_va_q         <= {vab_q[31:16], 6'd0, trap_vec_now, 2'b00};
                d_prim_pa_q         <= {vab_q[31:16], 6'd0, trap_vec_now, 2'b00};
                d_prim_is_vec_q     <= 1'b1;
                d_prim_burst_est_q  <= 1'b0;
                d_prim_addr_held_q  <= 1'b1;
              end
            end else begin
              v_tgt             = {vab_q[31:16], trap_vec_now, 8'h00};
              cps_q[CPS_RE_BIT] <= cfg_q[CFG_RV_BIT];
              pc1_q             <= v_tgt;
              pc0_q             <= v_tgt + 32'd4;
              fetch_va_q        <= v_tgt;
              cfg_cd_act_q      <= cfg_q[CFG_CD_BIT];
            end
          end
        end // if (warn_lat_q) ... else

        // -----------------------------------------------------------------
        // Unified IPB FIFO Update (single assignment per cycle)
        // -----------------------------------------------------------------
        if (ipb_flush_all) begin
          ipb_head_q <= 2'd0;
          ipb_tail_q <= 2'd0;
          ipb_cnt_q  <= 3'd0;
        end else if (ipb_keep_one) begin
          new_h = ipb_pop_en ? (ipb_head_q + 2'd1) : ipb_head_q;
          if (ipb_push_en && !(btc_push_en && (ipb_cnt_q > 3'd1))) begin
            ipb_insn_q[ipb_tail_q]   <= i_i;
            ipb_pc_q[ipb_tail_q]     <= if_prim_va_q;
            ipb_ierr_q[ipb_tail_q]   <= if_prim_err;
            ipb_itlb_m_q[ipb_tail_q] <= if_prim_itlb_m_q;
            ipb_itlb_p_q[ipb_tail_q] <= if_prim_itlb_p_q;
          end
          if (btc_push_en) begin
            ipb_insn_q[new_h + 2'd1]   <= btc_hw0;
            ipb_pc_q[new_h + 2'd1]     <= btc_tgt_base;
            ipb_ierr_q[new_h + 2'd1]   <= 1'b0;
            ipb_itlb_m_q[new_h + 2'd1] <= 1'b0;
            ipb_itlb_p_q[new_h + 2'd1] <= 1'b0;
            if (btc_n_push >= 2'd2) begin
              ipb_insn_q[new_h + 2'd2]   <= btc_hw1;
              ipb_pc_q[new_h + 2'd2]     <= btc_tgt_base + 32'd4;
              ipb_ierr_q[new_h + 2'd2]   <= 1'b0;
              ipb_itlb_m_q[new_h + 2'd2] <= 1'b0;
              ipb_itlb_p_q[new_h + 2'd2] <= 1'b0;
            end
            if (btc_n_push == 2'd3) begin
              ipb_insn_q[new_h + 2'd3]   <= btc_hw2;
              ipb_pc_q[new_h + 2'd3]     <= btc_tgt_base + 32'd8;
              ipb_ierr_q[new_h + 2'd3]   <= 1'b0;
              ipb_itlb_m_q[new_h + 2'd3] <= 1'b0;
              ipb_itlb_p_q[new_h + 2'd3] <= 1'b0;
            end
            ipb_head_q <= new_h;
            ipb_tail_q <= new_h + 2'd1 + btc_n_push;
            ipb_cnt_q  <= 3'd1 + {1'b0, btc_n_push};
          end else begin
            ipb_head_q <= new_h;
            ipb_tail_q <= new_h + 2'd1;
            ipb_cnt_q  <= 3'd1;
          end
        end else begin
          if (ipb_push_en) begin
            ipb_insn_q[ipb_tail_q]   <= i_i;
            ipb_pc_q[ipb_tail_q]     <= if_prim_va_q;
            ipb_ierr_q[ipb_tail_q]   <= if_prim_err;
            ipb_itlb_m_q[ipb_tail_q] <= if_prim_itlb_m_q;
            ipb_itlb_p_q[ipb_tail_q] <= if_prim_itlb_p_q;
            ipb_tail_q               <= ipb_tail_q + 2'd1;
          end
          if (ipb_pop_en) begin
            ipb_head_q <= ipb_head_q + 2'd1;
          end
          ipb_cnt_q <= ipb_cnt_q + {2'b00, ipb_push_en} - {2'b00, ipb_pop_en};
        end
      end
    end
  end

  // Unused BTC word 3 (4-entry IPB holds delay slot + up to 3 BTC target words)
  logic unused_btc_words;
  assign unused_btc_words = (^btc_hw3) ^ btc_hit_valid[3];

`ifdef FORMAL
  `include "amd_am29050_props.sv"
`endif

endmodule
