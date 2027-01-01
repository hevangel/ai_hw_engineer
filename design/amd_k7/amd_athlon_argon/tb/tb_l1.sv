// Decoders, integer core and the memory system with a memory in l1.cpp and RAMs for the L2. Prints what test_l1.py compares.
// With BUS: the bus unit is in between, and the other side of the bus is in bus.h.
`ifdef BUS
`define MI output
`else
`define MI input
`endif
`define LS u_mem.u_l1.u_lsu
`define L2 u_mem.u_l1.u_lsu.u_ls2
`define MU u_mem.u_l1.u_miss
`define FE u_mem.u_l1.u_fetch
`define LL u_mem.u_l2
`define UN u_mem.u_l1.u_unc
`define WB u_mem.u_l1.u_wcb
`define TG u_mem.u_l1.u_lsu.u_dc.u_tags
`define DC u_mem.u_l1.u_lsu.u_dc
module tb_l1
    import k7_pkg::*;
#(
    parameter int SEEN = 60
) (
    input  logic              clk, rst_n,
    input  logic              calm,                 // no flushes of the TLBs at odd times
    input  logic              tell,                 // print each clock's events
    input  logic              stop,                 // no new instructions
    input  int                clock,
    input  logic [5:0]        pins,                 // INTR, NMI, SMI, INIT, STPCLK, A20M, active high
    output logic              stopped, smm,
    input  logic              d32, deliver,         // deliver: the processor itself starts handlers, and its registers say what the modes are
    input  logic [31:0]       limit,
    input  logic [5:0][15:0]  sels,
    input  logic [5:0]        modes,                // pg, wp, pse, pae, pge, user
    input  logic [31:0]       cr3,
    input  logic [3:0][23:0]  pdpte,
    input  logic [3:0]        pdpte_v,
    input  logic [3:0][1:0]   pdpte_t,
    input  logic [7:0][31:0]  seg_base,
    input  logic              go,
    input  logic [31:0]       go_eip,
    output logic [31:0]       bp_eip,
    input  logic              bp_taken,
    input  logic [3:0]        bp_last,
    input  logic [31:0]       bp_target,
    output logic              redo,
    output logic [31:0]       redo_eip,
    output logic              exc_v,
    output logic [4:0]        exc,
    output logic [1:0]        exc_by,               // 1: found by the AGU, 2: a comparison with a limit in the microcode
    output logic [31:0]       exc_what,             // what was compared
    output logic              shutdown, halted,
    output logic [2:0]        end_v,                // these instructions have retired
    output logic [2:0][31:0]  end_eip,
    output logic              end_vec,              // microcode
    output logic              began,                // a handler begins
    output logic              cr3_w, inv_w,         // MOV CR3 and INVLPG take effect; `temp` has the operand
    output logic [31:0]       exc_cr2, trap_eip,
    output logic [3:0]        exc_code,
    output logic              quiet,                // nothing is in flight
    output logic              ret_v,
    output logic [1:0]        instructions,
    output logic [31:0]       ret_eip,
    output logic [7:0][31:0]  arch,
    output logic [31:0]       temp,
    output logic [5:0][15:0]  arch_s,               // selectors
    output logic [31:0]       arch_ef, arch_df,
    output logic [31:0]       cs_now,               // base of CS
    output logic              part,                 // elements of a string, but not the last
    output logic [5:0]        arch_f,
    // Writes to the D-cache: of stores and of the walker
    output logic [1:0]        w_v, w_walk,
    output logic [1:0][1:0]   w_kind,
    output logic [1:0]        w_wp,             // of type WP
    output logic [1:0][35:0]  w_a,
    output logic [1:0][7:0]   w_be,
    output logic [1:0][63:0]  w_d,
    // Memory types, write buffers, L2
    input  logic              cd, ty_we,
    input  logic [31:0]       ty_a,
    input  logic [63:0]       ty_d,
    output logic              ty_bad,
    input  logic              wc_close,
    output logic              wc_empty,
    input  logic              l2_on,
    input  logic [1:0]        l2_ratio,
    input  logic              storm,                // SMI# and STPCLK# at random: SMBASE is where no program is
    input  logic              flip, flip_two,       // one bit from the RAMs is wrong; two
    input  logic [6:0]        flip_n,
    output logic              l2_one, l2_two,
    // Memory side: past the caches
    output logic              ur_v, ur_io, ur_strict,
    output logic [1:0]        ur_cmd,
    output logic [35:3]       ur_a,
    output logic [7:0]        ur_mask,
    `MI    logic              ur_ready, ua_v,
    `MI    logic [63:0]       ua_d,
    output logic              pw_v, pw_io, pw_last, pw_walk, pw_one,        // pw_one: a store that is not combined
    output logic [1:0]        pw_cmd,
    output logic [35:3]       pw_a,
    output logic [2:0]        pw_n,
    output logic [7:0]        pw_mask, pw_be,
    output logic [63:0]       pw_d,
    `MI    logic              pw_ready,
    // Memory side: lines
    output logic              sr_v, sr_io,
    output logic [2:0]        sr_cmd,
    output logic [2:0]        sr_id,
    output logic [29:0]       sr_line,
    `MI    logic              sr_ready,
    `MI    logic              sa_v,
    `MI    logic [2:0]        sa_id, sa_n,
    `MI    logic [63:0]       sa_d,
    `MI    logic [2:0]        sa_st,
    output logic              sw_v, sw_probe,
    output logic [29:0]       sw_line,
    output logic [2:0]        sw_n,
    output logic [63:0]       sw_d,
    `MI    logic              sw_ready,
    input  logic              sp_inv,
    `MI    logic              sp_v,
    `MI    logic [29:0]       sp_line,
    output logic              sp_done, sp_hit, sp_data,
    output logic [SEEN-1:0]   seen,
    output logic [12:0]       bad                   // rules of the specification that are broken
`ifdef BUS
    , input  logic            sysclk, connect, clkfwdrst, wake,
    output logic              procrdy, saddoutclk_n, sdata_oe,
    output logic [14:2]       saddout_n,
    input  logic [14:2]       saddin_n,
    input  logic              saddinclk_n, sfillval_n, sdatainval_n, sdataoutval_n,
    output logic [63:0]       sdata_out_n,
    output logic [7:0]        scheck_out_n,
    output logic [3:0]        sdataoutclk_n,
    input  logic [63:0]       sdata_in_n,
    input  logic [7:0]        scheck_in_n,
    input  logic [3:0]        sdatainclk_n,
    output logic              bus_idle, bus_one, bus_two, bus_err, bus_late,
    output logic [26:0]       bus_sip,
    output logic [25:0]       seen2
`endif
);
    cmd_t        cmd;
    pmode_t      mode;
    win_t        win;
    mop_t [2:0]  line;
    info_t       info;
    sreg_t       init, sreg;
    logic [REGS-1:0][31:0] init_r;
    logic        a20, down;
    assign smm = u_core.smm;
    logic after_reset;
    always_ff @(posedge clk) begin
        after_reset <= !rst_n;
        if (after_reset && storm) u_core.u_smm.base <= 32'h7e33_0000;
    end
    assign shutdown = down && halted;
    logic        tlb_flush, tlb_flush_all, tlb_inv, drain, ret_end;
    logic [31:12] tlb_lin;
    cl_t         redo_cl;
    mode_t       cmode;
    logic        flush, win_v, win_ready, v, ready, redirect, trap, old_v, ls_empty;
    logic [31:0] redirect_eip;
    cl_t         kill_cl, ret_cl;
    exc_t        trap_exc, exc_;
    pf_t         pf;
    logic [3:0]  ls_free;
    lsd_t [2:0]  lsd;
    lsa_t [2:0]  lsa;
    lss_t [2:0]  lss;
    res_t [1:0]  ldr;
    logic [1:0]  ld_miss, st_v, st_sync;
    logic        re_v;
    tag_t        re_tag;
    exc_t [1:0]  ld_exc, st_exc;
    tag_t [1:0]  st_tag;
    kill_t       kill;
    logic [2:0]  safe, ret, ret_st;
    tag_t        old;
    logic [4:0]  ret_line;
    logic [REGS-1:0][31:0] file;
    logic        exact, pd_v;
    logic [31:3] pd_a;
    pdpt_t       pd;
    assign mode = deliver ? paging(sreg, a20) : '{pg: modes[5], wp: modes[4], pse: modes[3], pae: modes[2], pge: modes[1], user: modes[0], a20: 1'b0, cr3: sreg.cr3[31:5], pdpte: pdpte,
                    pdpte_v: pdpte_v, cr3_t: sreg.cr3[4:3], pdpte_t: pdpte_t};
    always_comb begin
        init = sreg_reset(); init_r = regs_reset();
        init_r[R_DX] = '0;                                              // the programs begin with zeros, not with the signature
        init.base = seg_base; init.limit = {8{limit}}; init.cr0 = 32'h10; init.cr3 = cr3;
        init.attr[1][14] = d32; init.attr[2][14] = d32;
        for (int i = 0; i < 6; i++) init.sel[i] = sels[i];
    end
    assign {exc, exc_cr2, exc_code} = {exc_, pf};
    part_t ur, pw;
    assign sr_cmd = cmd;
    assign {ur_cmd, ur_a, ur_mask, ur_io} = ur;
    assign {pw_cmd, pw_a, pw_mask, pw_io} = pw;
    assign ur_strict = u_mem.u_l1.u_unc.strict;
    assign pw_walk = u_mem.u_l1.u_wcb.x_v && !u_mem.u_l1.u_wcb.mid;
    assign pw_one  = !pw_walk && u_mem.u_l1.u_wcb.h.k == B_ONE;

    // The rest of the memory side
    logic         pw_strict, bh_strict, sa_all, sw_sh;
    logic [3:0]   bh_v;
    pline_t [3:0] bh_line;
    logic [1:0]   sp_want;
    logic [2:0]   sp_next;
    moesi_t       sp_st;
`ifdef BUS
    k7_biu u_biu (.clk, .rst_n, .sysclk, .connect, .clkfwdrst, .procrdy, .saddout_n, .saddoutclk_n, .saddin_n, .saddinclk_n, .sfillval_n,
        .sdatainval_n, .sdataoutval_n, .sdata_out_n, .scheck_out_n, .sdata_oe, .sdataoutclk_n, .sdata_in_n, .scheck_in_n, .sdatainclk_n,
        .wake, .slow(), .err_one(bus_one), .err_two(bus_two), .err_data(bus_err), .late(bus_late), .sr_v, .sr_cmd(cmd), .sr_id, .sr_line,
        .sr_io, .sr_ready, .keep(l2_on), .sa_v, .sa_id, .sa_n, .sa_d, .sa_st, .sa_all, .sw_v, .sw_probe, .sw_sh, .sw_line, .sw_n, .sw_d,
        .sw_ready, .sp_v, .sp_want, .sp_next, .sp_line, .sp_done, .sp_hit, .sp_data, .sp_st, .ur_v, .ur, .ur_ready, .ua_v, .ua_d, .pw_v,
        .pw_strict, .pw, .pw_n, .pw_be, .pw_d, .pw_last, .pw_ready, .bh_v, .bh_line, .bh_strict);
    assign bus_idle = u_biu.idle && !sr_v && !sw_v && !ur_v && !pw_v;
    assign bus_sip  = u_biu.u_conn.sip;
    always_comb begin
        seen2 = '0;
        seen2[0]  = u_biu.p_done && u_biu.u_prb.x.vs;
        seen2[1]  = u_biu.p_done && u_biu.u_prb.x.ms;
        seen2[2]  = u_biu.vic_drop;
        seen2[3]  = u_biu.vic_share;
        seen2[4]  = u_biu.lost_v && |(u_biu.lost_i);
        seen2[5]  = sa_v && sa_all;
        seen2[6]  = u_biu.beat && u_biu.fm.drop && u_biu.f_n == 3'd7 && sa_st == L_S && u_biu.f_st inside {L_M, L_O};
        seen2[7]  = u_biu.u_rx.skip;
        seen2[8]  = bus_err;
        seen2[9]  = bus_one;
        seen2[10] = u_biu.credit == 5'd4 && u_biu.r_take;
        seen2[11] = u_biu.p_busy && u_biu.u_prb.n != '0;
        seen2[12] = u_biu.u_conn.st == 4'd8 && connect && !procrdy;
        seen2[13] = u_biu.u_conn.st == 4'd8 && (u_biu.want || wake);
        seen2[14] = u_biu.u_conn.st == 4'd7 && u_biu.u_conn.wake;
        seen2[15] = u_biu.r_take && u_biu.k_take;
        seen2[16] = !u_biu.m_one;
        seen2[17] = !u_biu.v_two;
        seen2[18] = &bh_v;
        seen2[19] = re_v;
        seen2[20] = u_biu.p_done && u_biu.u_prb.hit && u_biu.u_prb.st == L_O;
        seen2[21] = u_biu.beat && u_biu.double;
        seen2[22] = u_biu.c_v && u_biu.c_op == 5'd5;
        seen2[23] = bh_strict && `LS.x[0].v;
        seen2[24] = u_biu.u_prb.n > 4'd3;
        seen2[25] = u_mem.u_l1.rq_alone;
    end
`else
    assign {bh_v, bh_line, bh_strict, sa_all} = '0;
    assign sp_want = 2'd2;
    assign sp_next = sp_inv ? 3'd5 : 3'd6;
`endif

    // Static RAMs with a clock of their own. A wrong bit is wrong only in this read
    logic        ram_tick, ram_ce, ram_we;
    logic [15:0] ram_a;
    logic [71:0] ram_d, ram_q, ram [65536];
    always_ff @(posedge clk) if (ram_tick && ram_ce) begin
        if (ram_we) ram[ram_a] <= ram_d;
        else ram_q <= ram[ram_a] ^ (flip || flip_two ? 72'd1 << (flip_n < 7'd72 ? flip_n : 7'd0) : 72'd0) ^ (flip_two ? 72'd1 << (flip_n < 7'd71 ? flip_n + 7'd1 : 7'd1) : 72'd0);
    end
    always_comb for (int i = 0; i < 8; i++) arch[i] = file[i];
    assign temp  = inv_w ? {tlb_lin, 12'd0} : sreg.cr3;
    assign cs_now = sreg.base[1];
    assign cr3_w = tlb_flush;
    assign inv_w = tlb_inv;
    assign part  = ret_end && instructions == '0 && !u_core.u_int.u_icu.hw.start;
    assign began = ret_end && u_core.u_int.u_icu.hw.start;
    always_comb begin
        for (int i = 0; i < 6; i++) arch_s[i] = sreg.sel[i];
        arch_ef = file[R_EF]; arch_ef[16] = u_core.u_event.rf;              // RF only while it counts
        arch_df = file[R_DF];
    end

    // Now and then all TLBs are emptied. With the small L2 or tables behind a slow bus one instruction can need more than 1024 clocks
    // for its walks
`ifdef BUS
    localparam int EMPTY = 16383;
`elsif L2_SMALL
    localparam int EMPTY = 8191;
`else
    localparam int EMPTY = 1023;
`endif
    logic        c_we, ty_known, all_v, all_drop, all_done;
    logic [31:0] c_a;
    logic [63:0] c_d, ty_q;
    pm_mem_t     pm;
    err_t        err;
`ifdef BUS
    assign err = '{l2_one: l2_one, l2_two: l2_two, bus_one: bus_one, bus_two: bus_two, bus_data: bus_err};
`else
    assign err = '{l2_one: l2_one, l2_two: l2_two, default: 1'b0};
`endif
    k7_mem u_mem (.clk, .rst_n, .mode, .d32(cmode.d32), .cs_base(sreg.base[1]), .cs_limit(sreg.limit[1]), .tlb_flush, .tlb_flush_all(tlb_flush_all || (!calm && (clock & EMPTY) == 77)), .tlb_inv, .tlb_lin, .go, .go_eip,
        .flush, .win_v, .win, .win_ready(win_ready && !stop), .bp_eip, .bp_taken, .bp_last, .bp_target, .redo, .redo_eip,
        .redo_cl, .redirect, .redirect_eip, .kill_cl, .ret_cl, .trap, .ret(ret_end), .trap_exc, .trap_eip, .exact, .pd_v, .pd_a, .pd, .exc_v,
        .exc(exc_), .exc_pf(pf), .ls_free, .lsd, .lsa, .lss, .lsf, .ldr, .ldq, .ld_miss, .ld_exc, .st_v, .st_sync, .st_tag, .re_v, .re_tag,
        .st_exc, .kill, .safe, .old_v, .old, .ls_empty, .cd, .ty_we(ty_we || c_we), .ty_a(ty_we ? ty_a : c_a), .ty_d(ty_we ? ty_d : c_d), .ty_q, .ty_known, .ty_bad, .all_v, .all_drop, .all_done, .pm, .wc_close(wc_close || drain), .wc_empty,
        .l2_on, .l2_ratio, .l2_one, .l2_two, .ram_tick, .ram_ce, .ram_we, .ram_a, .ram_d, .ram_q, .ur_v, .ur, .ur_ready, .ua_v, .ua_d,
        .pw_v, .pw, .pw_n, .pw_be, .pw_d, .pw_last, .pw_ready, .pw_strict, .bh_v, .bh_line, .bh_strict, .sr_v, .sr_cmd(cmd), .sr_id, .sr_line, .sr_io, .sr_ready, .sa_v, .sa_id,
        .sa_n, .sa_d, .sa_st(moesi_t'(sa_st)), .sa_all, .sw_sh, .sw_v, .sw_probe, .sw_line, .sw_n, .sw_d, .sw_ready, .sp_v, .sp_want, .sp_next, .sp_line, .sp_done,
        .sp_hit, .sp_data, .sp_st);
    k7_core u_core (.clk, .rst_n, .init, .init_r, .flush, .win_v(win_v && !stop), .win, .win_ready, .redo, .redo_eip, .redo_cl, .redirect,
        .redirect_eip, .kill_cl, .ret_cl, .trap, .ret_end, .trap_exc, .trap_eip, .exc_v(exc_v && deliver), .exc(exc_), .exc_pf(pf), .ls_free, .lsd,
        .lsa, .lss, .ldr, .ld_miss, .ld_exc, .st_v, .st_sync, .st_tag, .st_exc, .re_v, .re_tag, .kill, .safe, .old_v, .old,
        .ls_quiet(ls_empty && wc_empty), .drain, .mode(cmode), .sreg, .tlb_flush, .tlb_flush_all, .tlb_inv, .tlb_lin, .exact, .pd_v, .pd_a, .pd, .pins(pins_t'(pins)), .go, .go_eip, .a20, .shutdown(down), .stopped, .halted, .v, .ready, .line, .info,
        .ret_v, .ret, .ret_st, .ret_n(instructions), .ret_eip, .ret_line, .arch(file), .arch_f,
        .ty_we(c_we), .ty_a(c_a), .ty_d(c_d), .ty_q, .ty_known, .ty_bad, .all_v, .all_drop, .all_done, .err, .pm);

    lsf_t             lsf;
    logic [1:0][63:0] ldq;
    tb_fpu u_fpu (.clk, .rst_n, .disp(u_core.u_int.disp), .line(u_core.u_int.line), .mop(line), .ldr, .ldq, .ld_miss, .kill, .ret, .ret_line,
        .hold(clock[1:0] == 2'd3), .lsf);

    assign quiet = u_core.u_int.u_icu.count == '0 && ls_empty && !v;

    // Who has found the exception, and which instructions are complete
    logic [31:0][1:0]  by;
    logic [31:0][31:0] what;
    logic [31:0]       first;                   // of the instruction that is not complete: a task switch goes on with the new EIP
    logic              inside_;
    always_ff @(posedge clk) begin
        if (ret != '0) begin inside_ <= !ret_end; if (!inside_) first <= u_core.u_int.u_icu.hw.eip[0]; end
        if (!rst_n || trap) inside_ <= 1'b0;
    end
    always_ff @(posedge clk) begin
        if (u_core.u_int.disp) by[u_core.u_int.line] <= '0;
        for (int p = 0; p < 3; p++) begin
            if (u_core.u_int.flt[3 + p].v) by[u_core.u_int.flt[3 + p].tag.line] <= 2'd1;
            if (u_core.u_int.flt[p].v && u_core.u_int.x_q[p].op == I_TRPS && u_core.u_int.x_q[p].cc == 4'd2) begin
                by[u_core.u_int.flt[p].tag.line] <= 2'd2; what[u_core.u_int.flt[p].tag.line] <= u_core.u_int.x_q[p].b;
            end
        end
    end
    always_comb begin
        exc_by = by[ret_line]; exc_what = what[ret_line];
        end_vec = u_core.u_int.u_icu.hw.atom;
        end_v   = end_vec ? {2'b00, instructions != '0} : ret;
        end_eip = u_core.u_int.u_icu.hw.eip;
        if (inside_) end_eip[0] = first;
    end

    // Writes. w_kind: 0: to the cache alone, 1: WT, 2: WC, 3: UC, CD, WP
    always_comb
        for (int n = 0; n < 2; n++) begin
            w_v[n]    = u_mem.u_l1.u_lsu.w_here[n] ? u_mem.u_l1.u_lsu.stored[n] : u_mem.u_l1.u_lsu.dp[n].v && u_mem.u_l1.u_lsu.dp[n].wr && u_mem.u_l1.u_lsu.wrote[n];
            w_walk[n] = u_mem.u_l1.u_lsu.c[n].k == K_WALK;
            w_a[n]    = {u_mem.u_l1.u_lsu.dp[n].page, u_mem.u_l1.u_lsu.dp[n].set[5:0], u_mem.u_l1.u_lsu.dp[n].bank, 3'd0};
            w_kind[n] = u_mem.u_l1.u_lsu.w_here[n] ? (u_mem.u_l1.u_lsu.c_mem[n].t == T_WB ? 2'd0 : u_mem.u_l1.u_lsu.c_mem[n].t == T_WT ? 2'd1 :
                                                    u_mem.u_l1.u_lsu.c_mem[n].t == T_WC ? 2'd2 : 2'd3) : 2'd0;
            w_wp[n]   = u_mem.u_l1.u_lsu.w_here[n] && u_mem.u_l1.u_lsu.c_mem[n].t == T_WP;
            w_be[n]   = u_mem.u_l1.u_lsu.dp[n].be;
            w_d[n]    = u_mem.u_l1.u_lsu.dp[n].d;
        end

    // Situations that the tests have to reach (SEEN in test_l1.py), and rules that hold in every clock
    logic trap_q;
    always_ff @(posedge clk) trap_q <= trap && !exc_v;
    // The requests to the L2 take turns: how many of others went while this one could have gone, too
    logic [7:0]      could;
    logic [7:0][3:0] passed;
    always_comb for (int i = 0; i < 8; i++) begin
        pline_t l;
        l = i > 5 ? `MU.im_line[i[0]] : `MU.m[i[2:0]].line;
        could[i] = (i > 5 ? `MU.im_v[i[0]] && `MU.is[i[0]] == `MU.IM_ASK : `MU.m[i[2:0]].v && `MU.m[i[2:0]].s == `MU.M_ASK) && !`MU.waits(l) && !`MU.held(l);
    end
    always_ff @(posedge clk) for (int i = 0; i < 8; i++)
        if (!rst_n || !could[i] || (`MU.mr_v && `MU.mr_ready && `MU.mr_id == 4'(i))) passed[i] <= '0;
        else if (`MU.mr_v && `MU.mr_ready && !`MU.mr_id[3]) passed[i] <= passed[i] + 4'd1;
    logic [5:0] hold;
    logic [7:0] late, slow;                     // clocks that the oldest access has waited for a port; slow: also a store without urgency
    logic       waits, needed;
    always_comb begin
        needed = `L2.can[`L2.first_i];
        for (int n = 0; n < 2; n++) needed = needed || (`LS.p[n].v && `LS.p[n].i == `L2.first_i && !`LS.p_go[n]);
        waits = `L2.first_v && (needed || (`L2.wr_v[0] && `L2.wr_i[0] == `L2.first_i && !`L2.wr_go[0]));
    end
    always_ff @(posedge clk) begin
        late <= rst_n && waits && (needed || `L2.urgent) ? late + 8'(late != '1) : '0;
        slow <= rst_n && waits ? slow + 8'(slow != '1) : '0;
    end
    always_comb begin
        logic clash_;
        clash_ = 1'b0;
        for (int i = 0; i < 2; i++) clash_ = clash_ || (`LS.q_v[i] && `LS.room > 2'(i) && !`LS.q_go[i] && `LS.x[0].v && !`LS.x[1].v);
        seen = '0;
        seen[0]  = |{`LS.s_take[0] && `LS.cv[0], `LS.s_take[1] && `LS.cv[1]};                               // forwarded
        seen[1]  = |{`LS.s_wait[0] && `LS.cv[0] && `LS.c[0].k == K_LOAD, `LS.s_wait[1] && `LS.cv[1] && `LS.c[1].k == K_LOAD};
        seen[2]  = |{`LS.s_data[0] && `LS.cv[0], `LS.s_data[1] && `LS.cv[1]};
        seen[3]  = clash_;                                                                                  // bank conflict
        seen[4]  = `L2.count > 6'd30;
        seen[5]  = `LS.w_fail;
        seen[6]  = `LS.x[0].v && `LS.x[1].v && `LS.x[0].part && !`LS.x[1].part;                             // second part and another access
        seen[7]  = &{`LS.w_v};                                                                              // two stores write
        seen[8]  = `MU.free == 1'b0;
        seen[9]  = `MU.mr_v && `MU.mr_cmd == C_UP;
        seen[10] = `MU.vc > 4'd2;
        seen[11] = `MU.ns == 2'd2 && `MU.nf == 2'd0;                                                        // the line was in another colour
        seen[12] = `MU.ns == 2'd2 && `MU.nf == 2'd1;                                                        // code that was data
        seen[13] = sp_done && sp_data;
        seen[14] = sp_done && sp_hit && !sp_data;
        seen[15] = trap && trap_exc == X_SYNC;
        seen[16] = trap && !exc_v && trap_exc == X_DPAGE;                                                   // confirmation
        seen[17] = trap && !exc_v && trap_exc == X_PAGE;
        seen[18] = `FE.confirm && ret_v;                                                                    // the fault was not real
        seen[19] = exc_v && exc_ == X_PAGE;
        seen[20] = exc_v && exc_ == X_DPAGE;
        seen[21] = `FE.job == 2'd2 && `FE.jtail;                                                            // predecoding again over a line's end
        seen[22] = `FE.cs_wait;
        seen[23] = `FE.cl_n[4];
        seen[24] = u_mem.u_l1.u_walk.st == 3'd4 && u_mem.u_l1.u_walk.op == 2'd2;                                        // PTE bits of a line that is not writable
        seen[25] = u_mem.u_l1.u_walk.dead;
        seen[26] = `L2.urgent && `L2.count >= 6'd24;
        seen[27] = `LS.p[0].v && !`LS.p_go[0];
        seen[28] = `LS.u_tlb.st == 2'd1 && `LS.u_tlb.done;                                                  // L2 TLB hit
        seen[29] = `LS.tq.v && `LS.tq.dirty;
        seen[30] = |`LS.st_sync;
        seen[31] = `MU.im_dv && `MU.im_v == 2'b11;
        seen[32] = u_mem.u_l1.ln_hit && u_mem.u_l1.ln_r && `MU.l_fill && !`MU.m[`MU.l_id].up;
        seen[33] = `L2.count != '0 && `L2.pop == 3'd4;
        seen[34] = `LS.m_v && !`LS.m_go;
        seen[35] = `LS.pf_v && killed(`LS.pf_tag, kill);
        seen[36] = `MU.ma_v && `MU.ma_id < 4'd6 && `MU.m[`MU.ma_id[2:0]].up && `MU.ma_st == L_I;
        seen[37] = `LS.d[0].v && `LS.d[0].o.split && `LS.h_q[0].miss && `LS.h[0].miss;                      // both lines miss
        seen[38] = `MU.pb_v && `MU.ns == '0 && !`MU.probe_ok;
        seen[39] = u_mem.u_l1.u_walk.r_v && u_mem.u_l1.u_walk.r_ok && u_mem.u_l1.u_walk.st inside {3'd3, 3'd4} && u_mem.u_l1.u_walk.in != u_mem.u_l1.u_walk.last;
        seen[40] = |{`LS.s_take[0] && `LS.cv[0] && `LS.c[0].t.msz == 3'd3, `LS.s_take[1] && `LS.cv[1] && `LS.c[1].t.msz == 3'd3};
        seen[41] = `LS.cv[0] && `LS.c[0].k == K_LOAD && `LS.c[0].split && `LS.c[0].t.msz == 3'd3 && `LS.hit[0];
        // L2
        seen[42] = `LL.st == `LL.READ && `LL.r_done;                        // a line from the L2
        seen[43] = `LL.st == `LL.OUT_PROBE;                                 // a line leaves for a new one
        seen[44] = `LL.st == `LL.OUT_SEND || `LL.st == `LL.OUT_DATA;        // and memory needs it
        seen[45] = `LL.turn;                                                // L1 gives back a line in between
        seen[46] = `LL.sr_v && `LL.sr_cmd == C_UP;                          // the right is asked for
        seen[47] = `LL.st == `LL.LOOK && `LL.j == `LL.J_UP && `LL.t[`LL.ji[2:0]].st != L_M && `LL.jc != C_UP;       // refused, and the line gone
        seen[48] = `LL.st == `LL.VIN_WRITE;
        seen[49] = `LL.st == `LL.FL_SEND;                                   // uncached access: the L2 has the only copy
        seen[50] = `LL.st == `LL.MG_WRITE;                                  // WT store
        seen[51] = `LL.err_one;
        // Write buffers, uncached accesses
        seen[52] = pw_v && pw_ready && !pw_last && pw_cmd == P_LWS;
        seen[53] = `WB.n[2];
        seen[54] = `UN.st == `UN.ASK && `UN.strict;
        seen[55] = `UN.st == `UN.HOLD && `UN.store;
        seen[56] = `UN.st == `UN.WRITE;                                     // bits of a table that is not cacheable
        seen[57] = `FE.once;
        seen[58] = u_mem.u_l1.u_miss.wb_close;                              // a line is needed that an open buffer has a part of
        seen[59] = `FE.job == 2'd1 && `FE.j_ok && `FE.last_q && `FE.m[`FE.jk].nc && `FE.p_mid;      // an instruction goes on behind such a line
        bad = '0;
        bad[12] = u_core.u_int.disp && u_core.u_int.info.drain && !(ls_empty && wc_empty);  // MOV CR and its kind wait for all stores (8.6)
        bad[11] = (u_core.u_int.div_done && (|u_core.u_int.ends[1:0] || u_core.u_int.mul_lo_v || u_core.u_int.mul_hi_v)) ||
                  (u_core.u_int.ends[0] && u_core.u_int.mul_lo_v) || (u_core.u_int.ends[1] && u_core.u_int.mul_hi_v);    // one result on each bus
`ifdef BUS
        // What the proof of the bus unit assumes: a line is on one way only
        for (int i = 0; i < 8; i++) if (u_biu.maf[i].v && u_biu.maf[i].cmd[4]) begin
            if (sw_v && !sw_probe && !u_biu.s_ok && sw_line == u_biu.maf[i].a[35:6]) bad[10] = 1'b1;
            if (u_biu.s_new && !sr_io && sr_line == u_biu.maf[i].a[35:6]) bad[10] = 1'b1;
            if (u_biu.u_new && !u_biu.ur.io && ur_a[35:6] == u_biu.maf[i].a[35:6]) bad[10] = 1'b1;
        end
        if (sw_v && !sw_probe && ((u_biu.s_new && !sr_io && sr_line == sw_line) || (u_biu.u_new && !u_biu.ur.io && ur_a[35:6] == sw_line))) bad[10] = 1'b1;
`endif
        for (int n = 0; n < 2; n++) begin
            // A line lies in one place
            bad[0] = bad[0] || (`TG.state[`TG.set[n]][0] != L_I && `TG.state[`TG.set[n]][1] != L_I && `TG.tag[0][`TG.set[n]] == `TG.tag[1][`TG.set[n]]);
            // A store writes only when the ICU has permitted it
            bad[1] = bad[1] || (`LS.c[n].v && `LS.c[n].k == K_WRITE && !`LS.c[n].t.senior);
            bad[2] = bad[2] || (st_v[n] && 5'(age(st_tag[n], kill.head) >> 2) >= u_core.u_int.u_icu.count && !killed(st_tag[n], kill));
        end
        bad[3] = `MU.vc > 4'd8;
        // The right of way (A38): a buffer is left for the oldest access and the walker, and it does not wait long for a port
        for (int i = 0; i < 6; i++) hold[i] = `MU.m[i].v && !`MU.m[i].move;
        bad[8] = &hold;
        bad[9] = late > 8'd24 || slow > 8'd128;       // a store without urgency goes last (A31): 35 clocks seen; the rest waits 12 at most
        bad[4] = `FE.cl_n > 5'd16;
        bad[5] = `L2.count > 6'd32;
        // A miss buffer of L1 asks again only when the L2 has finished with it
        if (`LL.mr_v && `LL.mr_ready && !`LL.mr_id[3] && `LL.t[`LL.mr_id[2:0]].v) bad[10] = 1'b1;
        // Strong order: no store gets into the D-cache while one that is not write-combining is on its way to memory
        for (int n = 0; n < 2; n++) for (int i = 0; i < 4; i++)
            if (`LS.w_here[n] && `LS.wrote[n] && `LS.c_mem[n].t == T_WB && `WB.h_v[i] && `WB.b[i].k != B_WC) bad[10] = 1'b1;
        for (int i = 0; i < 8; i++) if (passed[i] > 4'd8) bad[10] = 1'b1;
        // What the proofs assume: one line alone uses the D-cache, and it is not there before it comes
        bad[6] = `DC.line.v && (`DC.in[0].v || `DC.in[1].v);
        bad[6] = bad[6] || (`DC.in[1].v && `DC.in[1].wr && `DC.in[1].thru);                               // write-through: port 0 only
        if (`DC.line.v && `DC.line.op == L_FILL) begin
            bad[6] = bad[6] || !(`DC.line.st inside {L_S, L_E, L_O, L_M});
            for (int w = 0; w < 2; w++) for (int c = 0; c < 8; c++)
                bad[6] = bad[6] || (`TG.state[{3'(c), `DC.line.set[5:0]}][w] != L_I && `TG.stag[w][c][`DC.line.set[5:0]] == `DC.line.page);
        end
        // ICU and integer core, as in tb_core.sv
        bad[7] = (kill.v && !kill.all && 5'(age(kill.tag, kill.head) >> 2) >= u_core.u_int.u_icu.count) || (u_core.u_int.disp && u_core.u_int.restore) ||
                 (ldr[0].v && ldr[1].v && ldr[0].tag == ldr[1].tag) || (st_v == 2'b11 && st_tag[0] == st_tag[1]);
        for (int i = 0; i < 8; i++) begin
            for (int j = 0; j < i; j++)
                bad[7] = bad[7] || (u_core.u_int.res[i].v && u_core.u_int.res[j].v && u_core.u_int.res[i].tag == u_core.u_int.res[j].tag && u_core.u_int.res[i].own == u_core.u_int.res[j].own);
            if (u_core.u_int.res[i].v && !killed(u_core.u_int.res[i].tag, kill))
                bad[7] = bad[7] || (i < 6 ? !u_core.u_int.u_icu.rob[u_core.u_int.res[i].tag.line][u_core.u_int.res[i].tag.place].wx
                                          : !u_core.u_int.u_icu.rob[u_core.u_int.res[i].tag.line][u_core.u_int.res[i].tag.place].wm) ||
                         5'(age(u_core.u_int.res[i].tag, kill.head) >> 2) >= u_core.u_int.u_icu.count;
        end
    end

    always_ff @(posedge clk) if (tell && rst_n) begin
        // K: a miss in the first TLB of data (0) or code (1) ends with an entry of the second (1) or of the tables (2)
        // Q: a request to the L2. Y, in l1.cpp: to the system
        // J: a job of the L2 and its line. B: a probe of the L2 is answered
        if (`LL.st == `LL.LOOK) $write("J %0d %0d cmd %0d hit %0d state %0d %0d\n", clock, `LL.j, `LL.jc, `LL.hit, `LL.e[`LL.hw].st, {`LL.jl, 6'd0});
        if (`LL.st == `LL.FILL_END) $write("J %0d fill state %0d %0d\n", clock, `LL.t[`LL.ft].st, {`LL.t[`LL.ft].line, 6'd0});
        if (`LL.st == `LL.PB_TEST) $write("J %0d probe want %0d next %0d hit %0d state %0d to %0d data %0d; %0d\n", clock, `LL.jwant, `LL.jnext, `LL.hit, `LL.p_old, `LL.p_new, `LL.jdata, {`LL.jl, 6'd0});
        if (sp_done) $write("B %0d hit %0d data %0d state %0d %0d\n", clock, sp_hit, sp_data, `LL.sp_st, {sp_line, 6'd0});
        if (`MU.mr_v && `MU.mr_ready) $write("Q %0d %0d %0d %0d\n", clock, `MU.mr_id, `MU.mr_cmd, {`MU.mr_line, 6'd0});
        if (`LS.u_tlb.done && `LS.u_tlb.st != 2'd0) $write("K %0d 0 %0d %0d\n", clock, `LS.u_tlb.st, {`LS.u_tlb.mq_lin, 12'd0});
        if (`FE.u_tlb.done && `FE.u_tlb.st != 2'd0) $write("K %0d 1 %0d %0d\n", clock, `FE.u_tlb.st, {`FE.u_tlb.mq_lin, 12'd0});
        if (u_core.u_int.disp) for (int k = 0; k < 3; k++) if (line[k].v && line[k].op != I_MULR)
            $write("D %0d %0d %0d\n", clock, {u_core.u_int.line, 2'(k)}, info.eip[k]);
        for (int p = 0; p < 3; p++) begin
            if (u_core.u_int.x_v[p]) $write("I %0d %0d\n", clock, u_core.u_int.x[p].tag);
            if (u_core.u_int.a_v[p]) $write("G %0d %0d\n", clock, u_core.u_int.a[p].tag);
            if (lsa[p].v) $write("A %0d %0d\n", clock, lsa[p].tag);
            if (lss[p].v) $write("T %0d %0d\n", clock, lss[p].tag);
            if (u_core.u_int.res[3 + p].v) $write("X %0d %0d\n", clock, u_core.u_int.res[3 + p].tag);
            if (u_core.u_int.res[p].v) $write("X %0d %0d\n", clock, u_core.u_int.res[p].tag);
        end
        for (int i = 0; i < 2; i++) begin
            if (`LS.x[i].v && `LS.x[i].k != K_WALK) $write("%s %0d %0d\n", `LS.x[i].k == K_WRITE ? "C" : "S", clock, `LS.x[i].t.tag);
            if (ldr[i].v) $write("L %0d %0d\n", clock, ldr[i].tag);
            if (ld_miss[i]) $write("M %0d %0d\n", clock, `LS.d[i].o.t.tag);
        end
    end
endmodule
