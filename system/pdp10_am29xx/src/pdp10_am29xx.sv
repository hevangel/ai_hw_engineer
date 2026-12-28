`timescale 1ns/1ps
// DEC PDP-10 (KA10 processor) reconstructed from nine Am2901 slices and one
// Am2910 microsequencer. See spec/spec.md for the sourced contract and the
// assumption ledger.
//
// Clocking. One microcycle is one period of clk_i. The Am2901 latches its
// A/B operands while the clock is high and writes its register file while it
// is low; the Am2910, the control-store pipeline and all glue registers
// advance on the rising edge.
//
// Sampling rule. The Am2901 model keeps Y and the shift pins settled
// through the rising edge (the chip's hold time), after which its A/B
// latches reopen onto the register file just written in the low phase. The
// glue registers that hold a result past the cycle sample a copy of Y (and of the carry/overflow and shift-out pins) taken on the
// falling edge (y_q, cy0_q, ovr_q). The D bus must also be stable through
// the low phase, so a value that feeds back from Y into D goes through a
// second copy taken on the rising edge (y_p).
`ifndef PDP10_AM29XX_SV
`define PDP10_AM29XX_SV

module pdp10_am29xx (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [35:0] sw_i,          // console data switches (DATAI APR)
    input  logic [17:0] as_i,          // console address switches
    input  logic [4:0]  acond_i,       // address condition switches (SIMH ACOND)
    input  logic        resume_i,      // CONTINUE after a halt
    input  logic        tick_i,        // line-frequency clock tick
    input  logic        tty_fast_i,    // console output in 100 counts, not SIMH's 10000
    input  logic [18:0] mem_size_i,    // words of core present (1000000 = 256K)
    input  logic        kbd_valid_i,
    input  logic [7:0]  kbd_data_i,
    output logic        kbd_pop_o,
    output logic [7:0]  tty_data_o,
    output logic        tty_stb_o,
    input  logic        readin_i,      // console READ IN key (reader 104)
    input  logic        tape_att_i,    // a tape is in the reader
    input  logic        punch_att_i,   // the punch has tape
    output logic [31:0] tape_addr_o,   // reader tape: frame at this position
    input  logic        tape_valid_i,  //   is on the tape
    input  logic [7:0]  tape_data_i,
    output logic [7:0]  punch_data_o,
    output logic        punch_stb_o,
    input  logic        lpt_att_i,     // line printer has paper
    output logic        lpt_stb_o,     // character to the printer mechanism
    output logic [6:0]  lpt_data_o,
    output logic        lpt_clr_o,     // clear the printer's line
    input  logic [7:0]  dt_att_i,      // DECtape units with a tape mounted
    output logic [19:0] dt_rd_addr_o,  // DECtape word to read: {unit, block, word}
    input  logic [35:0] dt_rd_data_i,  // that word, one cycle later
    output logic        dt_wr_o,       // DECtape word write
    output logic [19:0] dt_wr_addr_o,
    output logic [35:0] dt_wr_data_o,
    input  logic [7:0]  dp_att_i,      // RP03 drives with a pack mounted
    input  logic [7:0]  dp_wprt_i,     // write-protected drives
    output logic [26:0] dp_rd_addr_o,  // disk word to read: {drive, word}
    input  logic [35:0] dp_rd_data_i,  // that word, one cycle later
    output logic        dp_wr_o,       // disk word write
    output logic [26:0] dp_wr_addr_o,
    output logic [35:0] dp_wr_data_o,
    // Architectural state for the panel and the oracle.
    output logic [17:0] pc_o,
    output logic [35:0] ir_o,
    output logic [17:0] ma_o,
    output logic [12:0] flags_o,
    output logic [6:0]  pih_o,
    output logic [6:0]  pie_o,
    output logic        pi_on_o,
    output logic        halted_o,
    output logic [11:0] microaddr_o,
    output logic [35:0] y_o,
    // Instruction trace (SIMH history order: state after the effective
    // address calculation, before execution).
    output logic        trace_o,
    output logic        trace_byf5_o,
    output logic [17:0] trace_pc_o,
    output logic [35:0] trace_ir_o,
    output logic [17:0] trace_ea_o,
    output logic [35:0] trace_ac_o,
    output logic [12:0] trace_flags_o,
    output logic        trace_pushovf_o,
    // Host access to memory and fast memory (addresses 0-17 are the ACs).
    input  logic [17:0] host_addr_i,
    input  logic [35:0] host_wdata_i,
    input  logic        host_we_i,
    input  logic        host_pc_we_i,
    output logic [35:0] host_rdata_o
);

  `include "pdp10_defs.svh"

  // uc_q is the control-word pipeline register; uc is the word the machine
  // executes, which a failed memory reference replaces (see mem_kill).
  pdp10_uc_pkg::pdp10_uc_t uc, uc_q, uc_rom;
  logic        mem_kill, mem_nxm;
  logic [11:0] micro_addr;

  // ------------------------------------------------------------ state
  logic [17:0] pc_q, ma_q, e_q, ia_q;
  logic [12:0] ir_q;                 // {opcode[8:0], ac[3:0]}
  logic [35:0] irw_q;
  logic        ind_q;
  logic [3:0]  ix_q;
  logic [35:0] fm [0:15];
  logic [8:0]  sc_q;
  logic        f1_q, f2_q, f3_q;
  logic [5:0]  bp_p_q, bp_s_q;
  // Flags (SIMH bit order): OVR CRY0 CRY1 FOV BYTI USER USERIO - - - - FXU DCK
  logic        fl_ovr, fl_cry0, fl_cry1, fl_fov, fl_byti, fl_user, fl_userio, fl_fxu, fl_dck;
  logic [12:0] flags;
  // Priority interrupt (bit 6 = level 1 ... bit 0 = level 7).
  logic [6:0]  pir_q, pih_q, pie_q;
  logic        pi_en_q, pi_pending_q, pi_cycle_q, pi_ov_q, pi_hold_q, pi_restore_q;
  logic [5:0]  pi_vect_q;
  logic        pc_inh_q, uuo_cycle_q, byf5_q, inst_fetch_q, halted_q, rdin_q;
  // Arithmetic processor flags.
  logic [2:0]  apr_irq_q;
  logic        clk_flg_q, clk_en_q, ov_irq_q, fov_irq_q, nxm_q, mem_prot_q, push_ovf_q;
  // Relocation and protection (DATAO APR).
  logic [17:0] rl_q, rh_q, pl_q, ph_q;
  logic        pflag_q;

  // ------------------------------------------------------------ datapath
  logic [35:0] y_bus, y_q, y_p, d_val, mem_rdata, io_rdata;
  logic        cy0, ovr, cy0_q, ovr_q, cy0_p;
  logic        rmsb, rlsb, qmsb, qlsb, rmsb_q, rlsb_q;
  logic        cn, cond;

  wire [8:0] opcode = ir_q[12:4];
  wire [3:0] acf = ir_q[3:0];
  wire [3:0] ac1 = acf + 4'd1;
  wire       cy1_q = cy0_q ^ ovr_q;

  always_comb begin
    unique case (uc.cn)
      CN_ZERO: cn = 1'b0;
      CN_ONE:  cn = 1'b1;
      CN_WRAP: cn = (bp_p_q < bp_s_q);
      CN_CYQ:  cn = cy0_p;     // previous word's carry, held all cycle
      default: cn = 1'b0;
    endcase
  end

  pdp10_datapath datapath (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .uc_i(uc),
      .d_i(d_val),
      .cn_i(cn),
      .f1_i(f1_q),
      .f3_i(f3_q),
      .f2_i(f2_q),
      .y_o(y_bus),
      .cy0_o(cy0),
      .ovr_o(ovr),
      .rmsb_o(rmsb),
      .rlsb_o(rlsb),
      .qmsb_o(qmsb),
      .qlsb_o(qlsb),
      .rmsb_q_o(rmsb_q),
      .rlsb_q_o(rlsb_q)
  );

  always_ff @(negedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      y_q <= 36'd0;
      cy0_q <= 1'b0;
      ovr_q <= 1'b0;
    end else begin
      y_q <= y_bus;
      cy0_q <= cy0;
      ovr_q <= ovr;
    end
  end

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      y_p <= 36'd0;
      cy0_p <= 1'b0;
    end else begin
      y_p <= y_q;
      cy0_p <= cy0_q;
    end
  end

  // ------------------------------------------------------------ memory
  // Addresses 0-17 are fast memory. In user mode other addresses are
  // relocated through the two KA10 protection/relocation registers.
  logic [17:0] phys;
  logic        fm_sel, prot_ok;
  logic        exec_ref;

  // Exec references: PI cycle, UUO cycle (the 40/41 trap words) and the
  // fetch of the trap instruction.
  assign exec_ref = pi_cycle_q || uuo_cycle_q;
  always_comb begin
    phys = ma_q;
    prot_ok = 1'b1;
    if (fl_user && !exec_ref) begin
      if (ma_q <= pl_q) phys = ma_q + rl_q;
      else if (ma_q[17] && ma_q <= ph_q && (!pflag_q || !uc_q.mem_we)) phys = ma_q + rh_q;
      else prot_ok = 1'b0;
    end
  end
  assign fm_sel = (ma_q < 18'o20);

  // A reference outside the relocation limits, or to core that is not
  // there, abandons the instruction as SIMH's KA10 does (Mem_read_ka /
  // Mem_write_ka return 1 and the instruction goes to "last"): the word
  // making the reference is replaced by one with no effects that jumps to
  // LAST (FABORT for an instruction fetch, which first takes a pending
  // interrupt), and the APR protection or non-existent-memory flag is set.
  // ASSUMPTION A9: SIMH's abort is the contract; the real KA10 timed out a
  // non-existent reference and continued with a word of zeros.
  assign mem_nxm = ({1'b0, phys} >= mem_size_i);
  assign mem_kill = rst_n_i && ((uc_q.d == D_MEM) || uc_q.mem_we) && !fm_sel &&
                    (!prot_ok || mem_nxm);
  always_comb begin
    uc = uc_q;
    if (mem_kill) begin
      uc = '0;
      uc.seq = SEQ_CJP;
      uc.cc = CC_TRUE;
      uc.next = uc_q.ir_load ? pdp10_uc_pkg::UA_FABORT : pdp10_uc_pkg::UA_LAST;
    end
  end

  // Console address switches (SIMH page_lookup_ka / address_conditions).
  // A reference to the virtual address in the address switches (not fast
  // memory, not the READ IN sequence) whose kind is selected in the address
  // condition switches (20 instruction fetch, 10 data fetch, 4 write) sets
  // the address-break flag (switch 1: APR CONI bit 14, an APR interrupt,
  // cleared by CONO APR 40000) and/or the address stop (switch 2): the
  // machine halts at the end of the instruction, SIMH's watch_stop at the
  // top of its loop. A read the instruction writes back (SIMH Mem_read with
  // its modify argument, microcode field rmw) counts as a write. The check
  // uses the word before the glue's abort, as SIMH checks before it
  // relocates or finds the memory missing.
  logic       adr_flag_q, wstop_q, a_mod, a_hit;
  logic [4:0] a_kind;
  always_comb begin
    unique case (uc_q.rmw)
      RMW_ONE: a_mod = 1'b1;
      RMW_IR5: a_mod = ir_q[5];
      default: a_mod = 1'b0;
    endcase
    a_kind = 5'd0;
    if (uc_q.ir_load) a_kind = 5'o20;
    else if (uc_q.d == D_MEM) a_kind = a_mod ? 5'o04 : 5'o10;
    if (uc_q.mem_we) a_kind = a_kind | 5'o04;
    a_hit = rst_n_i && !rdin_q && !fm_sel && ma_q == as_i && (a_kind & acond_i) != 5'd0;
  end

  logic [35:0] host_mem_rdata;
  // The RP10's DF10 data channel: its own core port, and it holds the
  // processor (CC_CHWAIT) while a service references core.
  logic [17:0] ch_addr;
  logic [35:0] ch_wdata, ch_rdata;
  logic        ch_we, ch_busy;
  pdp10_memory memory (
      .clk_i(clk_i),
      .cpu_addr_i(phys),
      .cpu_wdata_i(y_q),
      .cpu_we_i(uc.mem_we && !fm_sel && prot_ok),
      .cpu_rdata_o(mem_rdata),
      .host_addr_i(host_addr_i),
      .host_wdata_i(host_wdata_i),
      .host_we_i(host_we_i && host_addr_i >= 18'o20),
      .host_rdata_o(host_mem_rdata),
      .ch_addr_i(ch_addr),
      .ch_wdata_i(ch_wdata),
      .ch_we_i(ch_we),
      .ch_rdata_o(ch_rdata)
  );
  assign host_rdata_o = (host_addr_i < 18'o20) ? fm[host_addr_i[3:0]] : host_mem_rdata;

  // ------------------------------------------------------------ flags word
  assign flags = {fl_ovr, fl_cry0, fl_cry1, fl_fov, fl_byti, fl_user, fl_userio,
                  4'b0000, fl_fxu, fl_dck};

  // ------------------------------------------------------------ PI level
  logic [6:0] iob_pi, dev_pi, pi_req;
  logic       irq_any;
  logic [2:0] pi_enc;
  logic       apr_flg;

  assign apr_flg = (fl_ovr & ov_irq_q) | (fl_fov & fov_irq_q) | nxm_q | mem_prot_q | push_ovf_q |
                   adr_flag_q;
  always_comb begin
    iob_pi = dev_pi;
    if (pi_en_q && apr_irq_q != 3'd0 && apr_flg) iob_pi[7 - apr_irq_q] = 1'b1;
    if (clk_flg_q && clk_en_q && apr_irq_q != 3'd0) iob_pi[7 - apr_irq_q] = 1'b1;
    pi_req = pi_en_q ? ((iob_pi & pie_q) | pir_q) : pir_q;
    irq_any = 1'b0;
    pi_enc = 3'd0;
    for (int lvl = 1; lvl <= 7; lvl++) begin
      if (!irq_any && pi_enc == 3'd0) begin
        if (pih_q[7 - lvl]) pi_enc = 3'd7;            // blocked by a held level
        else if (pi_req[7 - lvl]) begin irq_any = 1'b1; pi_enc = 3'(lvl); end
      end
    end
    if (!irq_any) pi_enc = 3'd0;
  end

  // ------------------------------------------------------------ I/O
  wire [6:0] dev = {ir_q[9:4], ir_q[3]};
  logic [35:0] apr_coni, pi_coni;
  logic        par_en_q;
  assign apr_coni = {18'd0, 1'b0, push_ovf_q, fl_userio, adr_flag_q, mem_prot_q, nxm_q, 1'b0,
                     clk_en_q, clk_flg_q, 1'b0, fov_irq_q, fl_fov, 1'b0, ov_irq_q, fl_ovr, apr_irq_q};
  // Bit 15 (DEC bit 20) is the CPA parity-interrupt enable. No parity
  // errors occur in this model, so it is a flag only, as in SIMH.
  assign pi_coni = {18'd0, 2'b00, par_en_q, pih_q, pi_en_q, pie_q};

  logic [35:0] dev_rdata;
  logic        dev_keep;
  pdp10_io io (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .op_i(uc.io),
      .dev_i(dev),
      .wdata_i(y_q),
      .rdata_o(dev_rdata),
      .rkeep_o(dev_keep),
      .tape_att_i(tape_att_i),
      .punch_att_i(punch_att_i),
      .rdin_end_i(uc.misc == MISC_RDEND),
      .pi_o(dev_pi),
      .kbd_valid_i(kbd_valid_i),
      .kbd_data_i(kbd_data_i),
      .kbd_pop_o(kbd_pop_o),
      .tty_data_o(tty_data_o),
      .tty_stb_o(tty_stb_o),
      .tape_valid_i(tape_valid_i),
      .tape_data_i(tape_data_i),
      .tape_addr_o(tape_addr_o),
      .punch_data_o(punch_data_o),
      .punch_stb_o(punch_stb_o),
      .lpt_att_i(lpt_att_i),
      .lpt_stb_o(lpt_stb_o),
      .lpt_data_o(lpt_data_o),
      .lpt_clr_o(lpt_clr_o),
      .dt_att_i(dt_att_i),
      .dt_rd_addr_o(dt_rd_addr_o),
      .dt_rd_data_i(dt_rd_data_i),
      .dt_wr_o(dt_wr_o),
      .dt_wr_addr_o(dt_wr_addr_o),
      .dt_wr_data_o(dt_wr_data_o),
      .dp_att_i(dp_att_i),
      .dp_wprt_i(dp_wprt_i),
      .dp_rd_addr_o(dp_rd_addr_o),
      .dp_rd_data_i(dp_rd_data_i),
      .dp_wr_o(dp_wr_o),
      .dp_wr_addr_o(dp_wr_addr_o),
      .dp_wr_data_o(dp_wr_data_o),
      .ch_addr_o(ch_addr),
      .ch_rdata_i(ch_rdata),
      .ch_we_o(ch_we),
      .ch_wdata_o(ch_wdata),
      .mem_size_i(mem_size_i),
      .ch_busy_o(ch_busy),
      .tty_fast_i(tty_fast_i),
      .count_i((uc.cnt == CNT_TICK) ? 2'd1 :
               (fm_sel ? 2'd0 : ((uc.cnt == CNT_MEM) ? 2'd1 : ((uc.cnt == CNT_MEM2) ? 2'd2 : 2'd0)))),
      .evchk_i(uc.cnt == CNT_TICK)
  );

  always_comb begin
    unique case (dev)
      7'o000:  io_rdata = (uc.io == IOF_DATAI) ? sw_i : apr_coni;
      7'o001:  io_rdata = (uc.io == IOF_DATAI) ? 36'd0 : pi_coni;
      // A DATAI the device does not answer leaves SIMH's AR, which holds 0,,E.
      default: io_rdata = dev_keep ? {18'd0, e_q} : dev_rdata;
    endcase
  end

  // ------------------------------------------------------------ D bus
  wire [5:0]  bp_newp = (bp_p_q < bp_s_q) ? 6'(6'd36 - bp_s_q) : 6'(bp_p_q - bp_s_q);
  logic [35:0] bp_mask;
  always_comb begin
    bp_mask = 36'd0;
    for (int i = 0; i < 36; i++) if (6'(i) < bp_s_q) bp_mask[i] = 1'b1;
  end
  wire [17:0] pc_plus = pc_q + {17'd0, !pi_cycle_q};

  always_comb begin
    unique case (uc.d)
      D_ZERO:  d_val = 36'd0;
      D_MEM:   d_val = fm_sel ? fm[ma_q[3:0]] : mem_rdata;
      D_FMAC:  d_val = fm[acf];
      D_FMAC1: d_val = fm[ac1];
      D_FMX:   d_val = fm[ix_q];
      D_IMMR:  d_val = {18'd0, uc.imm};
      D_IMML:  d_val = {uc.imm, 18'd0};
      D_IMMB:  d_val = {uc.imm, uc.imm};
      D_PCW:   d_val = {flags, 5'd0, pc_plus};
      D_PC:    d_val = {18'd0, pc_q};
      D_E:     d_val = {18'd0, e_q};
      D_SWAP:  d_val = {y_p[17:0], y_p[35:18]};
      D_YP:    d_val = y_p;
      D_SC:    d_val = {27'd0, sc_q};
      D_UUOW:  d_val = {opcode, acf, 5'd0, e_q};
      D_DEV:   d_val = io_rdata;
      D_SW:    d_val = sw_i;
      D_MASK:  d_val = bp_mask;
      D_PNEW:  d_val = {bp_newp, 30'd0};
      D_IRW:   d_val = irw_q;
      D_PC1:   d_val = {18'd0, pc_q + 18'd1};
      D_ONES:  d_val = {36{1'b1}};
      D_SIGN:  d_val = {1'b1, 35'd0};
      // Floating-point field glue: exponent insert from SC, the true
      // exponent and the raw 9-bit exponent field of the previous Y, and the
      // sign-extended fraction of the previous Y.
      D_SCEXP:  d_val = {1'b0, sc_q[7:0], 27'd0};
      D_SCEXPN: d_val = {1'b0, ~sc_q[7:0], 27'd0};
      D_TEXP:   d_val = {27'd0, y_p[35] ? ~y_p[35:27] : y_p[35:27]};
      D_EXP9:   d_val = {27'd0, y_p[35:27]};
      D_FRAC:   d_val = {{9{y_p[35]}}, y_p[26:0]};
      D_FMSK:   d_val = 36'o000777777777;
      default: d_val = 36'd0;
    endcase
  end

  // ------------------------------------------------------------ conditions
  logic skip_c, tskip_c, cskip_c;
  always_comb begin
    logic [1:0] f, g;
    f = {y_q == 36'd0, y_q[35]} & opcode[1:0];
    skip_c = (opcode[2] != 1'b0) == (f == 2'b00);
    // CAI/CAM: Y = AC - operand; "less" is the true signed result N xor V.
    g = {y_q == 36'd0, y_q[35] ^ ovr_q} & opcode[1:0];
    cskip_c = (opcode[2] != 1'b0) == (g == 2'b00);
    unique case (opcode[2:1])
      2'd0: tskip_c = 1'b0;
      2'd1: tskip_c = (y_q == 36'd0);
      2'd2: tskip_c = 1'b1;
      default: tskip_c = (y_q != 36'd0);
    endcase
  end

  always_comb begin
    unique case (uc.cc)
      CC_FALSE:      cond = 1'b0;
      CC_TRUE:       cond = 1'b1;
      CC_IND:        cond = ind_q;
      CC_IDX:        cond = (ix_q != 4'd0);
      CC_PI_RQ:      cond = !pi_cycle_q && pi_pending_q && irq_any;
      CC_Y_ZERO:     cond = (y_q == 36'd0);
      CC_Y_NEG:      cond = y_q[35];
      CC_Y_RZERO:    cond = (y_q[17:0] == 18'd0);
      CC_Y_B18:      cond = y_q[17];
      CC_SKIP:       cond = skip_c;
      CC_TSKIP:      cond = tskip_c;
      CC_CY0:        cond = cy0_q;
      CC_OVR:        cond = ovr_q;
      CC_SC_ZERO:    cond = (sc_q == 9'd0);
      CC_F1:         cond = f1_q;
      CC_F3:         cond = f3_q;
      CC_AC_ZERO:    cond = (acf == 4'd0);
      CC_PI_CYCLE:   cond = pi_cycle_q;
      CC_PC_INH:     cond = pc_inh_q;
      CC_PI_HOLD:    cond = pi_hold_q;
      CC_PI_OV:      cond = pi_ov_q;
      CC_IO_BLK:     cond = (opcode[8:6] == 3'd7) && !acf[2];
      CC_FPD:        cond = fl_byti;
      CC_BYF5:       cond = byf5_q;
      CC_USER:       cond = fl_user;
      CC_IO_TRAP:    cond = fl_user && !fl_userio && !pi_cycle_q;
      CC_UUO_CYCLE:  cond = uuo_cycle_q;
      CC_Q_LSB:      cond = qlsb;
      CC_Q_MSB:      cond = qmsb;
      CC_RLSB:       cond = rlsb_q;
      CC_RMSB:       cond = rmsb_q;
      CC_PI_RESTORE: cond = pi_restore_q;
      CC_JFCL:       cond = (flags[12:9] & acf) != 4'd0;
      CC_Y_B1:       cond = y_q[34];
      CC_BP_WRAP:    cond = (bp_p_q < bp_s_q);
      CC_Y_LZERO:    cond = (y_q[35:18] == 18'd0);
      CC_SC_GT70:    cond = (sc_q > 9'd70);
      CC_Y_ISSIGN:   cond = (y_q == {1'b1, 35'd0});
      CC_IOI:        cond = (opcode[8:6] == 3'd7);
      CC_F2:         cond = f2_q;
      CC_RUN:        cond = !halted_q;
      CC_CHWAIT:     cond = ch_busy;
      CC_RUNGO:      cond = !halted_q && !ch_busy;
      CC_RDIN:       cond = rdin_q;
      CC_INST_FETCH: cond = inst_fetch_q;
      CC_Y_SIGNDIFF: cond = y_q[35] != y_q[34];
      CC_SC_NEG:     cond = sc_q[8];
      CC_Y_B8:       cond = y_q[27];
      CC_Y_B9:       cond = y_q[26];
      CC_Y_MAGZERO:  cond = (y_q[34:0] == 35'd0);
      CC_CSKIP:      cond = cskip_c;
      CC_SC_ONE:     cond = (sc_q == 9'd1);
      CC_FOVB:       cond = y_q[28] ^ y_q[27];
      CC_FNORM:      cond = (y_q[28] ^ y_q[27]) | (y_q[27] ^ y_q[26]);
      CC_FHALF:      cond = (y_q[28:0] == 29'o3000000000);
      CC_SC_B8:      cond = sc_q[8];
      CC_SC_FXU:     cond = sc_q[8] ^ sc_q[7];
      CC_SC_FXU6:    cond = (sc_q[8] ^ sc_q[7]) | (sc_q == 9'o600);
      CC_Y_B7:       cond = y_q[28];
      CC_Y_BIT8:     cond = y_q[8];
      CC_UFA:        cond = (opcode == 9'o130);
      CC_FSC:        cond = (opcode == 9'o132);
      default: begin
        if (uc.cc >= 7'd48 && uc.cc <= 7'd60) cond = ir_q[4'(uc.cc - 7'd48)];
        else cond = 1'b0;
      end
    endcase
  end

  // ------------------------------------------------------------ sequencer
  pdp10_microseq seq (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .uc_i(uc),
      .cond_i(cond),
      .op_i(opcode),
      .uc_o(uc_rom),
      .addr_o(micro_addr)
  );

  // Control-word pipeline register. Reset loads all zeros, which decodes as
  // JZ (jump to word 0, clear the stack) with no side effects.
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) uc_q <= '0;
    else uc_q <= uc_rom;
  end

  // ------------------------------------------------------------ glue registers
  // Shift counts (SIMH): a negative E counts -E mod 256; ROT and ROTC
  // read a negative E with zero low bits as 256.
  wire [7:0] e_neg = 8'(~e_q[7:0]) + 8'd1;
  wire [8:0] e_shc = e_q[17] ? {1'b0, e_neg} : {1'b0, e_q[7:0]};
  wire [8:0] e_shcr = e_q[17] ? ((e_q[7:0] != 8'd0) ? {1'b0, e_neg} : 9'o400)
                              : {1'b0, e_q[7:0]};

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      pc_q <= 18'd0; ma_q <= 18'd0; e_q <= 18'd0; ia_q <= 18'd0;
      ir_q <= 13'd0; irw_q <= 36'd0; ind_q <= 1'b0; ix_q <= 4'd0;
      sc_q <= 9'd0; f1_q <= 1'b0; f2_q <= 1'b0; f3_q <= 1'b0; bp_p_q <= 6'd0; bp_s_q <= 6'd0;
      fl_ovr <= 1'b0; fl_cry0 <= 1'b0; fl_cry1 <= 1'b0; fl_fov <= 1'b0; fl_byti <= 1'b0;
      fl_user <= 1'b0; fl_userio <= 1'b0; fl_fxu <= 1'b0; fl_dck <= 1'b0;
      pir_q <= 7'd0; pih_q <= 7'd0; pie_q <= 7'd0; pi_en_q <= 1'b0; pi_pending_q <= 1'b0;
      par_en_q <= 1'b0;
      pi_cycle_q <= 1'b0; pi_ov_q <= 1'b0; pi_hold_q <= 1'b0; pi_restore_q <= 1'b0;
      pi_vect_q <= 6'd0;
      pc_inh_q <= 1'b0; uuo_cycle_q <= 1'b0; byf5_q <= 1'b0; inst_fetch_q <= 1'b1;
      halted_q <= 1'b1; rdin_q <= 1'b0;
      apr_irq_q <= 3'd0; clk_flg_q <= 1'b0; clk_en_q <= 1'b0; ov_irq_q <= 1'b0;
      fov_irq_q <= 1'b0; nxm_q <= 1'b0; mem_prot_q <= 1'b0; push_ovf_q <= 1'b0;
      adr_flag_q <= 1'b0; wstop_q <= 1'b0;
      rl_q <= 18'd0; rh_q <= 18'd0; pl_q <= 18'o1777; ph_q <= 18'o1777; pflag_q <= 1'b0;
    end else begin
      // Host access and the panel START address.
      if (host_pc_we_i) begin
        pc_q <= host_wdata_i[17:0];
        halted_q <= 1'b0;
        wstop_q <= 1'b0;
      end
      if (resume_i) begin halted_q <= 1'b0; wstop_q <= 1'b0; end
      if (a_hit && acond_i[0]) adr_flag_q <= 1'b1;
      if (a_hit && acond_i[1]) wstop_q <= 1'b1;
      // READ IN: the read-in sequence runs from the halt loop with IR set
      // to an I/O instruction for the reader.
      if (readin_i && halted_q) begin
        rdin_q <= 1'b1;
        ir_q <= {3'b111, 7'o021, 3'b000};
      end
      if (tick_i) clk_flg_q <= 1'b1;
      // A new device request (or a programmed one) arms the PI check.
      if ((iob_pi & ~iob_q) != 7'd0) pi_pending_q <= 1'b1;
      if (uc.cc == CC_PI_RQ && !pi_cycle_q && pi_pending_q && pi_en_q && iob_pi == 7'd0)
        pi_pending_q <= 1'b0;

      if (mem_kill && !prot_ok) mem_prot_q <= 1'b1;
      else if (mem_kill) nxm_q <= 1'b1;

      unique case (uc.ma)
        MA_Y:     ma_q <= y_q[17:0];
        MA_PC:    ma_q <= pc_q;
        MA_IMM:   ma_q <= uc.imm;
        MA_E:     ma_q <= e_q;
        MA_YL:    ma_q <= y_q[35:18];
        MA_PIVEC: ma_q <= {12'd0, pi_vect_q[5:1], pi_vect_q[0] | pi_ov_q};
        MA_INC:   ma_q <= ma_q + 18'd1;
        default: ;
      endcase

      unique case (uc.pc)
        PCO_INC:    pc_q <= pc_q + 18'd1;
        PCO_Y:      begin pc_q <= y_q[17:0]; pc_inh_q <= 1'b1; end
        PCO_E:      begin pc_q <= e_q; pc_inh_q <= 1'b1; end
        PCO_INH:    pc_inh_q <= 1'b1;
        PCO_YNOINH: pc_q <= y_q[17:0];
        PCO_INCNP:  if (!pi_cycle_q && !pc_inh_q) pc_q <= pc_q + 18'd1;
        PCO_ENI:    pc_q <= e_q;
        default: ;
      endcase

      if (uc.eaop == EA_CAP || uc.eaop == EA_CAPLOAD) begin
        ind_q <= d_val[22];
        ix_q <= d_val[21:18];
      end
      if (uc.eaop == EA_LOAD || uc.eaop == EA_CAPLOAD) e_q <= y_q[17:0];

      if (uc.ir_load) begin
        ir_q <= d_val[35:23];
        irw_q <= d_val;
        ia_q <= ma_q;
      end

      unique case (uc.flg)
        FLG_ADD: begin
          if (cy1_q) fl_cry1 <= 1'b1;
          if (!pi_cycle_q) begin
            if (cy0_q) fl_cry0 <= 1'b1;
            if (ovr_q) fl_ovr <= 1'b1;
          end
        end
        FLG_NEG: begin
          if (cy1_q) fl_cry1 <= 1'b1;
          if (cy0_q) fl_cry0 <= 1'b1;
          if (ovr_q && !pi_cycle_q) fl_ovr <= 1'b1;
        end
        FLG_AOS: if (!pi_cycle_q) begin
          if (cy1_q) fl_cry1 <= 1'b1;
          if (cy0_q) fl_cry0 <= 1'b1;
          if (ovr_q) fl_ovr <= 1'b1;
        end
        FLG_OVR:  fl_ovr <= 1'b1;
        FLG_OVRG: if (!pi_cycle_q) fl_ovr <= 1'b1;
        FLG_DCK:  begin fl_ovr <= 1'b1; fl_dck <= 1'b1; end
        FLG_DCKG: if (!pi_cycle_q) begin fl_ovr <= 1'b1; fl_dck <= 1'b1; end
        FLG_CLR_BYTI: fl_byti <= 1'b0;
        FLG_SET_BYTI: fl_byti <= 1'b1;
        FLG_JRST: begin
          // SIMH kx10_cpu.c JRST with AC bit 2 (restore flags).
          fl_ovr <= y_q[35];
          fl_cry0 <= y_q[34];
          fl_cry1 <= y_q[33];
          fl_fov <= y_q[32];
          fl_byti <= y_q[31];
          fl_fxu <= y_q[24];
          fl_dck <= y_q[23];
          if (!fl_user) begin
            if (y_q[30]) fl_user <= 1'b1;
            fl_userio <= y_q[29] | fl_userio;
          end
          if (!y_q[29]) fl_userio <= 1'b0;
        end
        FLG_JFCL: begin
          if (acf[3]) fl_ovr <= 1'b0;
          if (acf[2]) fl_cry0 <= 1'b0;
          if (acf[1]) fl_cry1 <= 1'b0;
          if (acf[0]) fl_fov <= 1'b0;
        end
        FLG_CLR_USER_UP: if (uuo_cycle_q || pi_cycle_q) fl_user <= 1'b0;
        FLG_SET_USER: fl_user <= 1'b1;
        FLG_CLR_BYTI_USER: begin
          fl_byti <= 1'b0;
          if (uuo_cycle_q || pi_cycle_q) fl_user <= 1'b0;
        end
        FLG_FOV:  begin fl_ovr <= 1'b1; fl_fov <= 1'b1; end
        FLG_FXU:  begin fl_ovr <= 1'b1; fl_fov <= 1'b1; fl_fxu <= 1'b1; end
        FLG_FOVG: if (!pi_cycle_q) begin fl_ovr <= 1'b1; fl_fov <= 1'b1; end
        FLG_FXUG: if (!pi_cycle_q) begin fl_ovr <= 1'b1; fl_fov <= 1'b1; fl_fxu <= 1'b1; end
        FLG_CRY1: if (cy1_q) fl_cry1 <= 1'b1;
        FLG_FDCKG: if (!pi_cycle_q) begin fl_ovr <= 1'b1; fl_dck <= 1'b1; fl_fov <= 1'b1; end
        default: ;
      endcase

      unique case (uc.sc)
        SC_Y:    sc_q <= y_q[8:0];
        SC_DEC:  sc_q <= sc_q - 9'd1;
        SC_IMM:  sc_q <= uc.imm[8:0];
        SC_P:    sc_q <= {3'd0, bp_p_q};
        SC_S:    sc_q <= {3'd0, bp_s_q};
        SC_INC:  sc_q <= sc_q + 9'd1;
        SC_SHC:  sc_q <= e_shc;
        SC_SHCR: sc_q <= e_shcr;
        SC_Y8:   sc_q <= y_q[35:27];
        default: ;
      endcase

      unique case (uc.f1)
        FOP_CLR:   f1_q <= 1'b0;
        FOP_SET:   f1_q <= 1'b1;
        FOP_TGL:   f1_q <= ~f1_q;
        FOP_YNEG:  f1_q <= y_q[35];
        FOP_XYNEG: f1_q <= f1_q ^ y_q[35];
        FOP_CY0:   f1_q <= cy0_q;
        FOP_ASHOV: f1_q <= f1_q | (y_q[34] ^ f1_q);
        FOP_YB9:   f1_q <= y_q[26];
        default: ;
      endcase
      unique case (uc.f3)
        FOP_CLR:   f3_q <= 1'b0;
        FOP_SET:   f3_q <= 1'b1;
        FOP_TGL:   f3_q <= ~f3_q;
        FOP_YNEG:  f3_q <= y_q[35];
        FOP_XYNEG: f3_q <= f3_q ^ y_q[35];
        FOP_CY0:   f3_q <= cy0_q;
        FOP_ASHOV: f3_q <= f3_q | (y_q[34] ^ f1_q);
        FOP_YB9:   f3_q <= y_q[26];
        default: ;
      endcase
      unique case (uc.f2)
        FOP_CLR:   f2_q <= 1'b0;
        FOP_SET:   f2_q <= 1'b1;
        FOP_TGL:   f2_q <= ~f2_q;
        FOP_YNEG:  f2_q <= y_q[35];
        FOP_XYNEG: f2_q <= f2_q ^ y_q[35];
        FOP_CY0:   f2_q <= cy0_q;
        FOP_ASHOV: f2_q <= f2_q | (y_q[34] ^ f1_q);
        FOP_YB9:   f2_q <= y_q[26];
        default: ;
      endcase

      unique case (uc.misc)
        MISC_ISTART:   uuo_cycle_q <= 1'b0;
        MISC_DISP:     pc_inh_q <= 1'b0;
        MISC_UUO:      uuo_cycle_q <= 1'b1;
        MISC_CLR_UUO:  uuo_cycle_q <= 1'b0;
        MISC_SET_BYF5: byf5_q <= 1'b1;
        MISC_CLR_BYF5: byf5_q <= 1'b0;
        MISC_BPCAP:    begin bp_p_q <= y_q[35:30]; bp_s_q <= y_q[29:24]; end
        MISC_HALT:     halted_q <= 1'b1;
        MISC_RDEND:    begin halted_q <= 1'b0; rdin_q <= 1'b0; end
        MISC_ASTOP:    if (wstop_q) begin halted_q <= 1'b1; wstop_q <= 1'b0; end
        MISC_PUSHOVF:  push_ovf_q <= 1'b1;
        MISC_NOFETCH:  inst_fetch_q <= 1'b0;
        MISC_FETCH:    inst_fetch_q <= 1'b1;
        default: ;
      endcase

      unique case (uc.pi)
        PIO_START: begin
          pi_cycle_q <= 1'b1;
          pi_hold_q <= 1'b0;
          pi_ov_q <= 1'b0;
          pi_vect_q <= {2'b10, pi_enc, 1'b0};
        end
        PIO_HOLD_END: begin
          pir_q[7 - pi_enc_q] <= 1'b0;
          if (pi_en_q) pih_q[7 - pi_enc_q] <= 1'b1;
          pi_cycle_q <= 1'b0;
        end
        PIO_HOLD_OV:     pi_hold_q <= pi_ov_q;
        PIO_DISMISS:     pi_cycle_q <= 1'b0;
        PIO_CLR_OVHOLD:  begin pi_ov_q <= 1'b0; pi_hold_q <= 1'b0; end
        PIO_SET_OV:      pi_ov_q <= 1'b1;
        PIO_RESTORE_REQ: pi_restore_q <= 1'b1;
        PIO_RESTORE: begin
          pi_restore_q <= 1'b0;
          if (pi_en_q) begin
            for (int lvl = 1; lvl <= 7; lvl++) begin
              if (pih_q[7 - lvl] && ((pih_q & ~(7'h7f >> (lvl - 1))) == 7'd0)) begin
                pir_q[7 - lvl] <= 1'b0;
                pih_q[7 - lvl] <= 1'b0;
              end
            end
            pi_pending_q <= 1'b1;
          end
        end
        PIO_REVECT: if (irq_any) pi_vect_q <= {2'b10, pi_enc, 1'b0};
        default: ;
      endcase

      // Processor devices: APR (000) and PI (004).
      if (uc.io == IOF_CONO && dev == 7'o000) begin
        apr_irq_q <= y_q[2:0];
        if (y_q[3]) fl_ovr <= 1'b0;
        if (y_q[4]) ov_irq_q <= 1'b1;
        if (y_q[5]) ov_irq_q <= 1'b0;
        if (y_q[6]) fl_fov <= 1'b0;
        if (y_q[7]) fov_irq_q <= 1'b1;
        if (y_q[8]) fov_irq_q <= 1'b0;
        if (y_q[9]) clk_flg_q <= 1'b0;
        if (y_q[10]) clk_en_q <= 1'b1;
        if (y_q[11]) clk_en_q <= 1'b0;
        if (y_q[12]) nxm_q <= 1'b0;
        if (y_q[13]) mem_prot_q <= 1'b0;
        if (y_q[14]) adr_flag_q <= 1'b0;
        if (y_q[17]) push_ovf_q <= 1'b0;
      end
      if (uc.io == IOF_DATAO && dev == 7'o000) begin
        rh_q <= {y_q[8:1], 10'd0};
        rl_q <= {y_q[17:10], 10'd0};
        pflag_q <= y_q[18];
        ph_q <= {y_q[26:19], 10'o1777};
        pl_q <= {y_q[35:28], 10'o1777};
      end
      if (uc.io == IOF_CONO && dev == 7'o001) begin
        // SIMH dev_pi CONO: each bit applies in order.
        logic [6:0] nir, nih, nie;
        logic       nen;
        nir = pir_q; nih = pih_q; nie = pie_q; nen = pi_en_q;
        if (y_q[12]) begin nir = 7'd0; nih = 7'd0; nie = 7'd0; nen = 1'b0; par_en_q <= 1'b0; end
        if (y_q[7]) nen = 1'b1;
        if (y_q[8]) nen = 1'b0;
        if (y_q[9]) nie = nie & ~y_q[6:0];
        if (y_q[10]) nie = nie | y_q[6:0];
        if (y_q[11]) begin nir = nir | y_q[6:0]; pi_pending_q <= 1'b1; end
        if (y_q[14]) par_en_q <= 1'b1;
        if (y_q[15]) par_en_q <= 1'b0;
        pir_q <= nir; pih_q <= nih; pie_q <= nie; pi_en_q <= nen;
      end
    end
  end

  // Fast memory (the 16 accumulators): a register file, like core not
  // cleared by reset, so the host can load it while reset is held.
  always_ff @(posedge clk_i) begin
    if (host_we_i && host_addr_i < 18'o20) fm[host_addr_i[3:0]] <= host_wdata_i;
    // Under reset the control word is all zeros: no fast-memory write.
    if (uc.mem_we && fm_sel) fm[ma_q[3:0]] <= y_q;
    unique case (uc.fm)
      FMW_AC:   fm[acf] <= y_q;
      FMW_AC1:  fm[ac1] <= y_q;
      FMW_ACNZ: if (acf != 4'd0) fm[acf] <= y_q;
      default: ;
    endcase
  end

  // The level being serviced, for the hold at the end of an interrupt
  // instruction (SIMH set_pi_hold uses pi_enc from the interrupt).
  logic [2:0] pi_enc_q;
  logic [6:0] iob_q;
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      pi_enc_q <= 3'd0;
      iob_q <= 7'd0;
    end else begin
      iob_q <= iob_pi;
      if (uc.pi == PIO_START || (uc.pi == PIO_REVECT && irq_any)) pi_enc_q <= pi_enc;
    end
  end

  // ------------------------------------------------------------ outputs
  assign pc_o = pc_q;
  assign ir_o = irw_q;
  assign ma_o = ma_q;
  assign flags_o = flags;
  assign pih_o = pih_q;
  assign pie_o = pie_q;
  assign pi_on_o = pi_en_q;
  assign halted_o = halted_q;
  assign microaddr_o = micro_addr;
  assign y_o = y_q;

  assign trace_o = uc.trace;
  assign trace_byf5_o = byf5_q;
  assign trace_pc_o = byf5_q ? pc_q : ia_q;
  assign trace_ir_o = irw_q;
  assign trace_ea_o = e_q;
  assign trace_ac_o = fm[acf];
  assign trace_flags_o = flags;
  assign trace_pushovf_o = push_ovf_q;

endmodule

`endif
