// The core of the K6: fetch, branch prediction, decoders,
// microcode, execution engine, floating-point unit, special registers, caches and TLBs.
module k6_core
    import k6_pkg::*;
#(
    parameter int GEN = 0,          // 0: K6, 1 and 2: K6-2 (Model 8/[7:0] and 8/[F:8])
    parameter logic [3:0] STEP = GEN == 2 ? 4'hc : 4'h0
) (
    input  logic              clk, rst_n,        // the clock stands in Halt and stop grant
    input  logic              tsc_clk, tsc_rst_n,
    input  logic              model7,
    input  logic [2:0]        bf,                // as sampled at RESET
    // Self-test, while the core is in reset
    input  bist_t             bist,
    output logic [6:0]        bist_bad,
    input  logic [6:0]        bist_result,
    output logic              resting,           // the microcode waits, and nothing is under way
    output logic              wake,              // what it waits for is there
    input  logic              a20m,              // clear bit 20 of addresses
    input  logic              single, stop,
    input  logic              start,             // for tests: go to start_pc
    input  logic [31:0]       start_pc,
    input  logic              taken,             // for tests: turn the prediction of a conditional branch around
    // Bus unit
    output logic              p_v,
    output preq_t             preq,
    input  logic              p_ready,
    input  prsp_t             prsp,
    input  snoop_t            sn,
    output sreply_t           sr,
    input  logic              ordered,           // no write is on its way
    input  logic              ordered_s,         // K6-2: none that others wait for
    output logic              ew_off,            // K6-2: EWBE# does not count
    input  logic              bus_empty,         // no cycle at all
    // Requests of other pins
    input  logic              nmi_q, init_q, flush_q, smi_q, intr_q, stpclk_q,
    output logic              nmi_ack, init_ack, flush_ack, smi_ack,
    output logic              smm,               // system management mode
    // Results
    output logic              commit, exc_v, restart, kill,
    output logic [1:0]        commit_n,
    output logic [31:0]       commit_ipc, exc_pc, exc_info,
    output logic [5:0]        exc_code,
    output logic [31:0]       ipc,               // of the instruction in the decoder
    output stat_t             flags,
    output logic              idle,              // no store on its way
    // x87 errors
    input  logic              ignne,             // IGNNE# is low
    output logic              ferr               // FERR# is low
);
    // ---- Branch prediction ----
    logic             is_call, ret, ras_v, br_done, br_wrong, cond, predicted, ret_go, call, btc_clear;
    logic [31:0]      ras_top, ret_pc;
    bpi_t             bp_now, bp_new, br_from;
    logic             kl2, klm, ks2, sq_drop, sq_open;
    logic [2:0]       sq_n;
    logic             i_mhit, i_inv, i_put, i_clear;
    logic             st_go;                      // a store commits

    // ---- Fetch and decode ----
    logic [15:0][7:0] ib;
    pre_t [15:0]      ibp;
    logic [4:0]       avail;
    logic [31:0]      pc, br_seq, br_target, restart_pc;
    logic [3:0]       lpc, used, d_used, ilen0, second;
    logic [1:0]       count;
    logic [14:0]      sa1, sa2;
    logic             ready, valid, go, branch, jump, has_br, always_br, dec_smc;
    logic             vector, fault, v_two, v_lock, v_mem;
    logic [31:0]      fault_a;
    logic [2:0]       fault_code;
    exc_t             vexc;
    logic [7:0]       v_op, v_modrm;
    logic [1:0]       v_rep;
    env_t             v_env;
    logic [3:0]       v_seg;
    op_t [3:0]        ops, d_ops, u_ops, x_ops;
    quad_t            quad, u_quad;
    // Special registers
    seg_t [15:0]      seg;
    logic             pg, wp, cd, nw, pse, ci, user, ac, pm, vm, df, tlb_flush, tlb_inv, f_req, f_wb, f_done, sr_we;
    logic [31:0]      cr3, sr_rdata, sr_wdata;
    logic [19:0]      tlb_la;
    logic [10:0]      whcr;
    // K6-2
    logic             tlb_keep, w_glob, dpe, f_page, ordered_c, held, l_go, c_go, w_go, wmb_empty, lsu_idle;
    logic             pf_req, pf_pcd, pf_pwt, pf_ready;
    logic [28:0]      pf_a;
    logic [19:0]      f_pa;
    logic [63:0]      uwccr;
    logic [1:0]       ewbec;
    assign ew_off = ewbec[1];
    logic [4:0]       sr_num;
    logic [5:0]       sr_typ;
    // Sequencer
    // Events and debugging
    logic             evt_we, efl_sti, efl_iret, efl_enter, intf, tf, rf, de, trap, code_bp, evt_any, shaded, serial;
    logic             still, rest;               // no code is fetched; the memory control does nothing
    logic             alone, none_left, take, hold, sr_a32, sr_d32, retired, done;
    logic [2:0]       evt_kind;
    logic [31:0]      evt_rdata, trap_rdata, dr7, sr_ipc;
    logic [3:0][31:0] dr;
    logic [3:0]       commit_met;
    logic [1:0][3:0]  met;
    acc_t [1:0]       acc;
    logic             u_restart, u_on, u_busy, u_v, u_last, u_again, last, u_start;
    logic [11:0]      u_addr, u_entry, u_alt, hset_a, dha, aha;
    logic             aha_v;
    logic [1:0]       hset;
    emenv_t           u_now, u_first;
    quad_t            u_from;

    logic [28:0]      st_a, c2_a, l_a, c_a, c_va, d_la;
    logic             c2_v, i_use, i_hit, c_req, c_pcd, c_pwt, c_busy, c_v;
    logic [26:0]      i_fa;
    logic [31:0][7:0] i_data;
    pre_t [31:0]      i_pre, m_pre;
    logic [1:0]       w_req, w_done;
    logic [1:0][19:0] w_la;
    logic             w_wr, w_fault;
    logic [2:0]       w_code;
    logic [19:0]      w_page;
    tlbe_t            w_ent;

    k6_fetch #(.GEN(GEN)) fetch (.clk, .rst_n, .t_port(bist), .t_bad(bist_bad[5]), .pg, .a20m(a20m && !smm), .user, .base(seg[CS].base), .restart(restart || start || !rst_n),
        .restart_pc(!rst_n ? 32'hfff0 : start ? start_pc : restart_pc), .jump, .jump_pc(ret_go ? ret_pc : br_target),
        .cached(!ret_go), .br_pc(br_seq), .btc_clear, .st_v(st_go), .ib, .ibp, .avail, .pc, .lpc, .fault,
        .fault_a, .fault_code, .used, .taken(go), .sa1, .sa2, .st_addr(st_a[16:2]), .smc(dec_smc), .c2_v, .c2_a,
        .quiet(idle), .still, .i_a(i_fa), .i_use, .i_hit, .i_data, .i_pre, .c_req, .c_pcd, .c_pwt, .c_a, .c_busy, .c_v, .c_va,
        .c_data(prsp.data), .w_req(w_req[1]), .w_la(w_la[1]), .w_done(w_done[1]), .w_fault, .w_code, .w_page, .w_ent, .w_glob, .tlb_keep,
        .tlb_flush, .tlb_inv, .tlb_la);

    // ---- x87 errors ----
    // An unmasked exception is reported at the next instruction that waits for it. As long as one may still
    // come from an older instruction, such an instruction stays in the decoders
    logic             fp_v, fp_wait, sd_pop, fp_ready, fp_busy, fp_idle, sd_v, sd_none, es, unmasked, new_cw, fp_ins, fp_hold, settled;
    logic             ne, em, ts, mp, f_we;
    logic [37:0]      fp_what;
    logic [63:0]      fp_data, sd;
    logic [31:0]      fp_ip, f_rdata;
    logic [10:0]      fp_fop, v_fop;
    logic [2:0]       fp_n, f_num;
    logic [15:0]      fsw, fcw;
    logic [8:0][15:0] sel;
    // ASSUMPTION A91, A92: the instruction waits in the decoder, before it accesses memory
    assign settled = !fp_wait && !fp_busy;
    // ASSUMPTION A101: MMX and x87 instructions share registers, tags and TOS, but not a
    // unit. One kind waits in the decoder until the other is out of the way. In the clock in
    // which a wrong branch is discarded, x87 operations behind it have not been taken back yet
    logic             mmx_ins, x87_ins, mm_busy, mm_touch;
    logic [7:0][63:0] mm_rf;
    logic [3:0]       mm_we;
    logic [3:0][2:0]  mm_wa;
    logic [3:0][63:0] mm_wd;
    assign fp_hold = (fp_ins && (((unmasked || new_cw) && !settled) || (es && (!none_left || (!ne && !ignne))))) ||
        (mmx_ins && (!settled || (kill && !fp_idle))) || (x87_ins && mm_busy);
    always_ff @(posedge clk) begin
        ferr <= rst_n && es && (ferr || (fp_ins && settled && none_left && !u_busy && !restart && !start));
        new_cw <= rst_n && (new_cw && !settled);
        for (int i = 0; i < 4; i++) if (u_busy && is_ldcw(u_ops[i].op)) new_cw <= rst_n;
    end

    k6_decode #(.M8(GEN != 0)) dec (.clk, .rst_n, .ib, .ibp, .avail, .pc, .lpc, .fetch_fault(fault), .cs_limit(seg[CS].limit), .cs_d(seg[CS].big), .ss_b(seg[SS].big), .eflags_df(df),
        .single(single || alone), .fpu_na(em || ts), .wait_na(mp && ts), .mmx_ud(em), .fpu_err(es && ne), .fpu_quiet(settled && !es && fp_idle), .fp_ins, .mmx_ins, .x87_ins, .v_fop, .ras_top, .ras_v, .flush(restart || start),
        .ready(go), .valid, .ops(d_ops), .second, .count, .used(d_used), .ilen0, .ipc, .branch, .is_call, .ret, .ret_pc, .br_seq,
        .br_target, .vector, .exc(vexc), .v_two, .v_op, .v_modrm, .v_rep, .v_lock, .v_env, .v_seg);

    always_comb begin
        has_br    = 1'b0;
        always_br = 1'b0;
        for (int i = 0; i < 4; i++) if (d_ops[i].op[37:31] == {ID_SPEC, 4'd0}) begin
            has_br = 1'b1;
            if (d_ops[i].op[30:26] == CC_TRUE) always_br = 1'b1;
        end
    end
    logic follow;                                // the branch is predicted as taken; a call has no operation for it
    // A target behind the code limit is not followed. The branch faults, if it is taken
    logic beyond;
    assign beyond = branch && br_target > seg[CS].limit;
    assign follow = branch && !beyond && (predicted || !has_br || always_br);

    assign cond      = has_br && !always_br && !beyond;
    // ASSUMPTION A108: branches of the ROM have the prediction that the ROM holds
    assign predicted = bp_now.cnt[1] ^ taken;
    assign ret_go    = go && ret;
    // Near CALL: direct by a short decoder, indirect by the ROM
    assign call      = vector ? vexc == X_NONE && !v_two && v_op == 8'hff && v_modrm[5:3] == 3'd2 : is_call && branch;
    always_comb begin
        bp_new     = bp_now;
        bp_new.v   = cond && branch;
        bp_new.dir = predicted;
        // The pointer of the return stack as this instruction leaves it
        bp_new.sp  = bp_now.sp + 4'(go && call) - 4'(ret_go);
    end
    k6_bpred bpred (.clk, .rst_n, .at(br_seq[3:0]), .info(bp_now), .cond(go && bp_new.v), .dir(predicted), .done(br_done),
        .wrong(br_wrong), .from(br_from), .push(go && call), .pop(ret_go), .push_a(br_seq), .top(ras_top), .top_v(ras_v));
    // The target cache forgets when the code cache or the code TLB miss or lose anything
    assign btc_clear = i_clear || (i_inv && i_mhit) || i_put || w_req[1] || tlb_flush || tlb_inv;
    // An event comes in place of the next instruction. Alone: an instruction waits until nothing is under way
    assign alone  = serial || shaded;
    assign take   = evt_any && !u_busy && ready && !restart && !start && (none_left || !alone);
    assign hold   = evt_any || (alone && !none_left);
    assign go     = valid && !u_busy && ready && !restart && !start && !hold && !fp_hold;
    always_comb begin
        x_ops = d_ops;
        if (beyond && has_br && !always_br)
            for (int i = 0; i < 4; i++) if (d_ops[i].op[37:31] == {ID_SPEC, 4'd0}) x_ops[i].op[25] = 1'b1;
        if (beyond && (!has_br || always_br))
            for (int i = 0; i < 4; i++) if (count == 2'd1 || second[i]) x_ops[i] = i == 0 || !second[i - 1] ? fault_op(X_LIM) : NOOP;
    end
    assign used   = restart || start || take ? 4'd0 : valid && !go ? 4'd0 : d_used;
    assign jump   = (go && follow) || ret_go;      // a RET always jumps: to the prediction

    // ---- Microcode ----
    // The decoders keep their next instruction until the ROM has given all groups of this one
    assign u_start = go && vector && vexc == X_NONE;
    assign v_mem   = v_modrm[7:6] != 2'b11;
    assign u_first = take ? '{default: '0, npc: ipc, evt: 1'b1} : '{v_modrm[5:3], v_modrm[2:0], v_env.a32, v_env.d32, is_string(v_two, v_op) || (!v_two && v_op == 8'hd7) ?
        (v_env.seg_v ? {1'b0, v_env.seg} : DS) : v_seg, v_lock, 12'd0, br_seq, 1'b0, v_fop};
    k6_uent entries (.event_v(take), .kind(evt_kind), .two(v_two), .op(v_op), .mem(v_mem), .ext(v_modrm[5:3]), .rm(v_modrm[2:0]), .rep(v_rep),
        .lock(v_lock), .pm, .vm, .d32(v_env.d32), .entry(u_entry));
    k6_useq useq (.clk, .rst_n, 
        .start(u_start || take), .entry(u_entry), .env_in(u_first), .ss_b(seg[SS].big),
        .restart(u_restart || start), .restart_u(u_on && !start), .restart_ua(exc_v ? (aha_v ? aha : dha) : u_addr),
        .restart_env(u_from.env), .busy(u_busy), .valid(u_v), .ready(ready && !u_restart && !start), .ops(u_ops), .last(u_last), .again(u_again),
        .alt(u_alt), .env(u_now));
    always_ff @(posedge clk) begin
        if (u_restart) begin
            u_quad <= u_from;
            // The handler of a fault runs from the ROM, also behind an instruction of the decoders,
            // and all of it belongs to the instruction that faulted
            if (exc_v) begin
                u_quad.emc    <= 1'b1;
                u_quad.second <= '0;
                u_quad.ipc    <= exc_pc;
            end
        end
        else if (take || (go && vector)) u_quad <= quad;
        if (hset[0]) dha <= hset_a;
        if (hset[1]) {aha_v, aha} <= {1'b1, hset_a};
        else if (last || exc_v) aha_v <= 1'b0;
        if (!rst_n) begin
            aha_v  <= 1'b0;
            u_quad <= '0;
        end
    end
    always_comb begin
        quad = '{1'b1, vector && vexc == X_NONE, 1'b0, u_first, second, vector ? 2'd0 : count, ilen0, ipc, sa1, sa2, bp_new};
        if (take) quad = '{1'b1, 1'b1, 1'b0, u_first, 4'd0, 2'd0, 4'd0, ipc, sa1, sa2, bp_new};
        if (u_busy) begin
            quad       = u_quad;
            quad.bp.v  = 1'b0;
            quad.last  = u_last;
            // The field for the next group is free in the last one. Own: 1 if the instruction starts again
            quad.count = 2'(u_last && !u_again && !u_now.evt);
            quad.env   = u_now;
        end
    end
    assign ops    = u_busy ? u_ops : take ? {{3{NOOP}}, limm(T7, ipc)} : x_ops;

    // ---- Execution ----
    logic        lu2_v, su2_v, su2_ready, su2_older, lu2_wait, lu2_done, lu2_fault, su2_done, su2_fault;
    logic        lu2_park, lm_done, lu2_safe, su2_safe, lm_safe, lu1_go, su1_go, st_adv;
    logic [2:0]  lu2_skip;
    logic [5:0]  lu2_code, su2_code;
    logic [37:0] lu1_op, su1_op;
    logic [31:0] lu1_ea, su1_ea, su2_info, su2_ea;
    logic [37:0] su2_op;
    logic [63:0] lu2_data, lm_data, su2_data;
    k6_exec #(.GEN(GEN)) exec (.clk, .rst_n, .in_v(go || take || (u_v && !u_restart && !start)), .in_ops(ops), .in_quad(quad),
        .in_alt(u_busy ? 32'(u_alt) : follow ? br_seq : br_target), .in_untaken(!u_busy && branch && !follow), .ready,
        .quiet(idle && ordered && fp_idle && !f_req && (!still || (rest && bus_empty))), .u_restart, .u_on, .br_done, .br_wrong, .br_from, .kl2, .klm, .ks2, .sq_drop, .sq_open, .sq_n, .last, .u_addr, .hset_a, .u_from, .hset, .lu2_v, .su2_v, .su2_ready, .su2_older, .lu2_wait, .lu2_skip, .lu2_op(),
        .su2_op, .lu2_ea(), .su2_ea, .su2_data, .lu2_done, .lu2_fault, .su2_done, .su2_fault,
        .lu2_data, .su2_info, .lu2_code, .su2_code, .lu2_park, .lm_done, .lm_data,
        .lu2_safe, .su2_safe, .lm_safe, .lu1_go, .su1_go, .lu1_op, .su1_op, .lu1_ea, .su1_ea, .sr_num, .sr_rdata, .sr_we,
        .sr_typ, .sr_wdata, .sr_ipc, .sr_a32, .sr_d32, .met, .commit_met, .none_left, .stop(stop || evt_any || serial), .restart, .kill, .commit, .exc_v, .restart_pc, .commit_ipc, .exc_pc, .exc_info, .commit_n,
        .st_go, .st_adv, .dec_smc, .st_addr(st_a[16:2]), .dec_ipc(ipc), .exc_code, .flags,
        .fp_v, .fp_what, .fp_data, .fp_ip, .fp_fop, .fp_n, .fp_wait, .fp_ready, .fp_busy, .sd_v, .sd_none, .sd, .sd_pop,
        .mm_rf, .mm_we, .mm_wa, .mm_wd, .mm_touch, .mm_busy);

    k6_fpu fpu (.clk, .rst_n, .in_v(fp_v), .in_op(fp_what), .in_data(fp_data), .in_ip(fp_ip), .in_fop(fp_fop), .ready(fp_ready),
        .la_v(lu1_go && lu1_op[35:32] == M_LDF && lu1_op[21:17] != 5'd10), .la(lu1_ea), .la_sel(sel[lu1_op[29:26]]), .sd_v, .sd_none, .sd, .sd_pop, .sa(su2_ea),
        .sa_sel(sel[su2_op[29:26]]), .commit_n(fp_n), .kill, .cs(sel[CS]), .busy(fp_busy), .idle(fp_idle), .es, .unmasked,
        .sw(fsw), .cw(fcw), .sr_num(f_num), .sr_we(f_we), .sr_wdata, .sr_rdata(f_rdata), .mm_rf, .mm_we, .mm_wa, .mm_wd, .mm_touch);

    k6_sys #(.GEN(GEN), .STEP(STEP)) sys (.clk, .rst_n, .tsc_clk, .tsc_rst_n, .model7, .bf, .bist_bad(bist_result), .num(sr_num), .rdata(sr_rdata), .we(sr_we), .typ(sr_typ), .wdata(sr_wdata), .exc_v, .exc_pc,
        .ipc(sr_ipc), .a32(sr_a32), .d32(sr_d32), .retired, .init(init_ack), .smm, .evt(evt_rdata), .trap(trap_rdata), .evt_we, .efl_sti,
        .efl_iret, .efl_enter, .intf, .tf, .rf, .de, .dr, .dr7,
        .exc_info, .exc_code, .fetch_a(fault_a), .fetch_code(fault_code), .seg, .pg, .wp, .cd, .nw, .pse, .ci, .user, .ac,
        .pm, .vm, .cr3, .whcr, .df, .sel, .ne, .em, .ts, .mp, .fsw, .fcw, .f_rdata, .f_num, .f_we, .tlb_flush, .tlb_keep, .f_req, .f_wb, .f_done,
        .f_page, .f_pa, .uwccr, .ewbec, .dpe);

    assign retired = commit && commit_n != 2'd0;
    assign done    = (retired || last) && !exc_v;
    k6_events events (.clk, .rst_n, .nmi_q, .init_q, .flush_q, .smi_q, .intr_q, .stpclk_q, .nmi_ack, .init_ack, .flush_ack, .smi_ack,
        .evt_we, .wdata(sr_wdata), .sti(efl_sti), .iret(efl_iret), .enter(efl_enter), .intf, .tf, .retired, .trap, .code_bp,
        .smm, .resting, .wake, .quiet(idle && ordered && fp_idle && rest && bus_empty && !f_req), .rdata(evt_rdata), .any(evt_any), .kind(evt_kind), .shaded);
    logic ecmd;
    assign ecmd = evt_we && !sr_wdata[EV_IO];
    always_ff @(posedge clk)
        if (!rst_n || restart || start) still <= 1'b0;
        else if (ecmd && sr_wdata[EV_STILL]) still <= 1'b1;
    k6_debug debug (.clk, .rst_n, .dr, .dr7, .de, .tf, .rf, .acc, .met, .pc(seg[CS].base + ipc), .go, .code_bp,
        .commit, .exc_v, .done, .commit_met, .taken(ecmd && sr_wdata[EV_TRAP]), .no_step(efl_enter || (ecmd && sr_wdata[EV_ENTER])),
        .smi(smi_ack), .rsm(ecmd && sr_wdata[EV_RSM]), .drop(sr_wdata[EV_DROP]), .trap, .rdata(trap_rdata), .serial);

    // ---- Load and store path ----
    logic          d_hit, s_we, s_req, s_pcd, s_pwt, s_nofill, s_done, s_wb, s_denied, l_req, l_pcd, l_pwt, l_v;
    logic          d_lock, d_rd, fill_v, s_ms, s_last, l_ms, l_lock, l_flush, l_split, l_half, l_alone, w_user;
    logic [63:0]   d_data, s_data, l_data;
    logic [7:0]    s_be, l_be;
    mesi_t         s_state, s_now, s_new, d_state, d_new;
    assign s_state = s_ms ? INV : s_now;
    logic [26:0]   fill_a, d_a, d_adr, i_a;
    logic          s_sect, d_vic, d_idx, d_vl, d_sect, d_set, d_put, d_clear, i_sect;
    logic [9:0]    d_ix;
    logic [255:0]  d_line, fill;
    k6_lsu #(.GEN(GEN)) lsu (.clk, .rst_n, .t_port(bist), .t_bad(bist_bad[6]), .kill, .kl2, .klm, .ks2, .sq_drop, .sq_open, .sq_n, .acc, .a20m(a20m && !smm), .ordered, .pg, .wp, .user, .cd, .nw, .ac, .seg, .lu1_go, .su1_go, .lu1_op, .su1_op, .lu1_ea,
        .su1_ea, .lu2_v, .lu2_wait, .lu2_safe, .lu2_skip, .lu2_done, .lu2_fault, .lu2_park, .lu2_data, .lu2_code, .lm_safe,
        .lm_done, .lm_data, .su2_v, .su2_ready, .su2_older, .su2_safe, .su2_data, .su2_none(sd_none && su2_op[35:32] == M_STF), .su2_done,
        .su2_fault, .su2_info, .su2_code, .st_go, .st_adv, .st_a, .idle(lsu_idle), .c2_v, .c2_a, .d_la, .d_hit, .d_data, .s_state,
        .s_we, .s_be, .s_data, .s_new, .d_lock, .d_rd, .s_req, .s_pcd, .s_pwt, .s_nofill, .s_ms, .s_last,
        .s_done, .s_wb, .s_denied, .l_req, .l_ms, .l_lock, .l_flush, .l_split, .l_half, .l_alone, .tia_v(tlb_inv), .tia_la(tlb_la),
        .l_a, .l_be, .l_pcd, .l_pwt, .l_v, .l_data, .fill_v, .fill_a, .w_req(w_req[0]), .w_wr, .w_user, .w_la(w_la[0]), .w_done(w_done[0]),
        .w_fault, .w_code, .w_ent, .w_glob, .tlb_keep, .pf_req, .pf_a, .pf_pcd, .pf_pwt, .pf_ready, .ordered_c, .tlb_flush, .tlb_inv, .tlb_la);
    k6_dcache dcache (.clk, .rst_n, .t(bist), .t_bad(bist_bad[4:3]), .l_a(d_la), .l_hit(d_hit), .l_data(d_data), .s_a(c2_a), .s_state(s_now), .s_sect, .s_we, .s_be,
        .s_data, .s_new, .m_a(d_a), .m_vic(d_vic), .m_idx(d_idx), .m_vl(d_vl), .m_ix(d_ix), .m_state(d_state),
        .m_sect(d_sect), .m_adr(d_adr), .m_line(d_line), .m_set(d_set), .m_put(d_put), .m_new(d_new), .m_data(fill),
        .clear(d_clear));
    k6_icache icache (.clk, .rst_n, .t(bist), .t_bad(bist_bad[2:0]), .f_a(i_fa), .f_use(i_use), .f_hit(i_hit), .f_data(i_data), .f_pre(i_pre), .m_a(i_a),
        .m_hit(i_mhit), .m_sect(i_sect), .m_inv(i_inv), .m_put(i_put), .m_data(fill), .m_pre, .clear(i_clear));
    // ---- Write merge buffer (K6-2, Model 8/[F:8]) ----
    // m_: the store as the memory control sees it
    logic        m_req, m_pcd, m_pwt, m_nofill, m_ms, m_last, m_sect, m_whole, m_weak, m_done, m_wb, m_denied;
    logic [28:0] m_a;
    logic [7:0]  m_be;
    logic [63:0] m_data;
    mesi_t       m_state;
    if (GEN == 2) begin : merge
        k6_wmb wmb (.clk, .rst_n, .uwccr, .ewbec, .uncached(cd || ci), .s_req, .s_a(c2_a), .s_be, .s_data, .s_pcd, .s_pwt, .s_nofill, .s_ms,
            .s_last, .s_state, .s_sect, .s_done, .s_wb, .s_denied, .c2_v, .m_req, .m_a, .m_be, .m_data, .m_pcd, .m_pwt, .m_nofill, .m_ms,
            .m_last, .m_state, .m_sect, .m_whole, .m_weak, .m_done, .m_wb, .m_denied, .held,
            .l_req, .l_plain(!l_pcd && !l_ms && !l_lock), .l_a, .l_go, .c_req, .c_plain(!c_pcd), .c_busy, .c_a, .c_go, .w_req(w_req != 2'b00), .w_go,
            .ordered, .ordered_s, .ordered_c, .empty(wmb_empty));
    end else begin : merge
        assign {m_req, m_a, m_be, m_data, m_pcd, m_pwt, m_nofill, m_ms, m_last, m_state, m_sect} =
            {s_req, c2_a, s_be, s_data, s_pcd, s_pwt, s_nofill, s_ms, s_last, s_state, s_sect};
        assign {m_whole, m_weak} = 2'b00;
        assign {s_done, s_wb, s_denied} = {m_done, m_wb, m_denied};
        assign {l_go, c_go, w_go, wmb_empty} = 4'b1111;
        assign ordered_c = ordered;
    end
    assign idle = lsu_idle && wmb_empty;
    k6_mem #(.GEN(GEN)) mem (.clk, .rst_n, .cd, .wp, .pse, .ci, .cr3(cr3[31:12]), .cr3_pcd(cr3[4]), .cr3_pwt(cr3[3]), .whcr, .uwccr, .dpe, .s_req(m_req),
        .s_a(m_a), .s_be(m_be), .s_data(m_data), .s_pcd(m_pcd), .s_pwt(m_pwt), .s_nofill(m_nofill), .s_ms(m_ms), .s_last(m_last), .s_state(m_state), .s_sect(m_sect),
        .s_done(m_done), .s_wb(m_wb), .s_denied(m_denied), .s_whole(m_whole), .s_weak(m_weak), .held, .pf_req, .pf_a, .pf_pcd, .pf_pwt, .pf_ready, .l_req(l_req && l_go), .l_a, .l_be,
        .l_pcd, .l_pwt, .l_ms, .l_lock, .l_flush, .l_split, .l_half, .l_alone, .l_v, .l_data, .fill_v, .fill_a, .c_req(c_req && c_go), .c_a, .c_pcd, .c_pwt, .c_v, .c_va, .c_busy, .rest, .w_req(w_req & {2{w_go}}), .w_la,
        .w_wr, .w_user({user, w_user}), .w_drop(tlb_flush || tlb_inv), .w_done, .w_fault, .w_code, .w_page, .w_ent, .w_glob, .d_lock, .d_rd, .d_a, .d_vic, .d_idx,
        .d_vl, .d_ix, .d_state, .d_sect, .d_adr, .d_line, .d_set, .d_put, .d_clear, .d_new, .fill, .i_a,
        .i_hit(i_mhit), .i_sect, .i_inv, .i_put, .i_clear, .i_pre(m_pre), .sn, .sr,
        .f_req, .f_wb, .f_done, .f_page, .f_pa, .p_v, .p(preq), .p_ready, .r(prsp));
endmodule
