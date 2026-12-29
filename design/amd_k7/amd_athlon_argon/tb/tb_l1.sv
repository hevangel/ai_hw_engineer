// Decoders, integer core and the first-level caches with a memory in l1.cpp. Prints what test_l1.py compares.
module tb_l1
    import k7_pkg::*;
#(
    parameter int SEEN = 42
) (
    input  logic              clk, rst_n,
    input  logic              calm,                 // no flushes of the TLBs at odd times
    input  logic              tell,                 // print each clock's events
    input  logic              stop,                 // no new instructions
    input  int                clock,
    input  logic              d32,
    input  logic [5:0]        modes,                // pg, wp, pse, pae, pge, user
    input  logic [31:5]       cr3,
    input  logic [3:0][23:0]  pdpte,
    input  logic [3:0]        pdpte_v,
    input  logic [7:0][31:0]  seg_base,
    input  logic              tlb_flush, tlb_inv,
    input  logic [19:0]       tlb_lin,
    input  logic              go,
    input  logic [31:0]       go_eip,
    output logic [31:0]       bp_eip,
    input  logic              bp_taken,
    input  logic [3:0]        bp_last,
    input  logic [31:0]       bp_target,
    output logic              redo,
    output logic [31:0]       redo_eip,
    output logic              exc_v,
    output logic [2:0]        exc,
    output logic [31:0]       exc_cr2, trap_eip,
    output logic [3:0]        exc_code,
    output logic              quiet,                // nothing is in flight
    output logic              ret_v,
    output logic [1:0]        instructions,
    output logic [31:0]       ret_eip,
    output logic [7:0][31:0]  arch,
    output logic [31:0]       temp,                 // register 8
    output logic [5:0]        arch_f,
    // Writes to the D-cache: of stores and of the walker
    output logic [1:0]        w_v, w_walk,
    output logic [1:0][35:0]  w_a,
    output logic [1:0][7:0]   w_be,
    output logic [1:0][63:0]  w_d,
    // Memory side
    output logic              mr_v,
    output logic [2:0]        mr_cmd,
    output logic [2:0]        mr_id,
    output logic [29:0]       mr_line,
    input  logic              mr_ready,
    input  logic              ma_v,
    input  logic [2:0]        ma_id, ma_n,
    input  logic [63:0]       ma_d,
    input  logic [2:0]        ma_st,
    output logic              mw_v, mw_probe,
    output logic [29:0]       mw_line,
    output logic [2:0]        mw_n,
    output logic [63:0]       mw_d,
    input  logic              mw_ready,
    input  logic              pb_v, pb_inv,
    input  logic [29:0]       pb_line,
    output logic              pb_done, pb_hit, pb_data,
    output logic [SEEN-1:0]   seen,
    output logic [9:0]        bad                   // rules of the specification that are broken
);
    cmd_t        cmd;
    pmode_t      mode;
    mode_t       dmode;
    win_t        win;
    mop_t [2:0]  dec, line;
    info_t       info, path;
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
    exc_t [1:0]  ld_exc, st_exc;
    tag_t [1:0]  st_tag;
    kill_t       kill;
    logic [2:0]  safe, ret, ret_st;
    tag_t        old;
    logic [4:0]  ret_line;
    logic [REGS-1:0][31:0] file;
    assign mode = '{pg: modes[5], wp: modes[4], pse: modes[3], pae: modes[2], pge: modes[1], user: modes[0], cr3: cr3, pdpte: pdpte,
                    pdpte_v: pdpte_v};
    assign dmode = '{d32: d32, ss32: d32, default: '0};
    assign {exc, exc_cr2, exc_code} = {exc_, pf};
    assign mr_cmd = cmd;
    assign redo = v && ready && info.redo;
    assign redo_eip = info.redo_eip;
    always_comb for (int i = 0; i < 8; i++) arch[i] = file[i];
    assign temp = file[8];

    k7_l1 u_l1 (.clk, .rst_n, .mode, .d32, .cs_base(seg_base[1]), .tlb_flush, .tlb_flush_all(!calm && clock[9:0] == 10'd77), .tlb_inv, .tlb_lin, .go, .go_eip,
        .flush, .win_v, .win, .win_ready(win_ready && !stop), .bp_eip, .bp_taken, .bp_last, .bp_target, .redo, .redo_eip,
        .redo_cl(info.redo_cl), .redirect, .redirect_eip, .kill_cl, .ret_cl, .trap, .ret(ret != 3'd0), .trap_exc, .trap_eip, .exc_v,
        .exc(exc_), .exc_pf(pf), .ls_free, .lsd, .lsa, .lss, .lsf, .ldr, .ldq, .ld_miss, .ld_exc, .st_v, .st_sync, .st_tag,
        .st_exc, .kill, .safe, .old_v, .old, .ls_empty, .mr_v, .mr_cmd(cmd), .mr_id, .mr_line, .mr_ready, .ma_v, .ma_id, .ma_n, .ma_d,
        .ma_st(moesi_t'(ma_st)), .mw_v, .mw_probe, .mw_line, .mw_n, .mw_d, .mw_ready, .pb_v, .pb_inv, .pb_line, .pb_done, .pb_hit,
        .pb_data);
    k7_decode u_dec (.clk, .rst_n, .flush, .mode(dmode), .in_v(win_v && !stop), .in(win), .in_ready(win_ready), .out_v(v), .out(dec),
        .info, .out_ready(ready));
    tb_micro u_micro (.dec, .info, .line, .path);
    k7_int u_int (.clk, .rst_n, .in_v(v), .in(line), .info(path), .in_ready(ready), .seg_base, .redirect, .redirect_eip, .kill_cl,
        .trap, .trap_exc, .trap_eip, .ls_free, .lsd, .lsa, .lss, .ldr, .ld_miss, .ld_exc, .st_v, .st_sync, .st_tag, .st_exc, .kill,
        .ret_v, .ret, .ret_st, .ret_eip, .ret_line, .ret_cl, .safe, .old_v, .old, .arch(file), .arch_f);

    lsf_t             lsf;
    logic [1:0][63:0] ldq;
    tb_fpu u_fpu (.clk, .rst_n, .disp(u_int.disp), .line(u_int.line), .mop(line), .ldr, .ldq, .ld_miss, .kill, .ret, .ret_line,
        .hold(clock[1:0] == 2'd3), .lsf);

    // MULR is not an instruction of its own
    logic [LINES-1:0] pair;
    always_comb instructions = 2'(ret[0]) + 2'(ret[1] && !pair[ret_line]) + 2'(ret[2]);
    always_ff @(posedge clk) if (u_int.disp) pair[u_int.line] <= info.vec;
    assign quiet = u_int.u_icu.count == '0 && ls_empty && !v;

    // Writes
    always_comb
        for (int n = 0; n < 2; n++) begin
            w_v[n]    = u_l1.u_lsu.dp[n].v && u_l1.u_lsu.dp[n].wr && u_l1.u_lsu.wrote[n];
            w_walk[n] = u_l1.u_lsu.c[n].k == K_WALK;
            w_a[n]    = {u_l1.u_lsu.dp[n].page, u_l1.u_lsu.dp[n].set[5:0], u_l1.u_lsu.dp[n].bank, 3'd0};
            w_be[n]   = u_l1.u_lsu.dp[n].be;
            w_d[n]    = u_l1.u_lsu.dp[n].d;
        end

    // Situations that the tests have to reach (SEEN in test_l1.py), and rules that hold in every clock
    logic trap_q;
    always_ff @(posedge clk) trap_q <= trap && !exc_v;
`define LS u_l1.u_lsu
`define L2 u_l1.u_lsu.u_ls2
`define MU u_l1.u_miss
`define FE u_l1.u_fetch
`define TG u_l1.u_lsu.u_dc.u_tags
`define DC u_l1.u_lsu.u_dc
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
        seen[9]  = `MU.mr_v && mr_cmd == C_UP;
        seen[10] = `MU.vc > 4'd2;
        seen[11] = `MU.ns == 2'd2 && `MU.nf == 2'd0;                                                        // the line was in another colour
        seen[12] = `MU.ns == 2'd2 && `MU.nf == 2'd1;                                                        // code that was data
        seen[13] = pb_done && pb_data;
        seen[14] = pb_done && pb_hit && !pb_data;
        seen[15] = trap && trap_exc == X_SYNC;
        seen[16] = trap && !exc_v && trap_exc == X_DPAGE;                                                   // confirmation
        seen[17] = trap && !exc_v && trap_exc == X_PAGE;
        seen[18] = `FE.confirm && ret_v;                                                                    // the fault was not real
        seen[19] = exc_v && exc_ == X_PAGE;
        seen[20] = exc_v && exc_ == X_DPAGE;
        seen[21] = `FE.job == 2'd2 && `FE.jtail;                                                            // predecoding again over a line's end
        seen[22] = `FE.cs_wait;
        seen[23] = `FE.cl_n[4];
        seen[24] = u_l1.u_walk.st == 3'd4 && u_l1.u_walk.op == 2'd2;                                        // PTE bits of a line that is not writable
        seen[25] = u_l1.u_walk.dead;
        seen[26] = `L2.urgent && `L2.count >= 6'd24;
        seen[27] = `LS.p[0].v && !`LS.p_go[0];
        seen[28] = `LS.u_tlb.st == 2'd1 && `LS.u_tlb.done;                                                  // L2 TLB hit
        seen[29] = `LS.tq.v && `LS.tq.dirty;
        seen[30] = |`LS.st_sync;
        seen[31] = `MU.im_dv && `MU.im_v == 2'b11;
        seen[32] = u_l1.ln_hit && u_l1.ln_r && `MU.l_fill && !`MU.m[`MU.l_id].up;
        seen[33] = `L2.count != '0 && `L2.pop == 3'd4;
        seen[34] = `LS.m_v && !`LS.m_go;
        seen[35] = `LS.pf_v && killed(`LS.pf_tag, kill);
        seen[36] = ma_v && ma_id < 3'd6 && `MU.m[ma_id].up && ma_st == 3'(L_I);
        seen[37] = `LS.d[0].v && `LS.d[0].o.split && `LS.h_q[0].miss && `LS.h[0].miss;                      // both lines miss
        seen[38] = `MU.pb_v && `MU.ns == '0 && !`MU.probe_ok;
        seen[39] = u_l1.u_walk.r_v && u_l1.u_walk.r_ok && u_l1.u_walk.st inside {3'd3, 3'd4} && u_l1.u_walk.in != u_l1.u_walk.last;
        seen[40] = |{`LS.s_take[0] && `LS.cv[0] && `LS.c[0].t.msz == 3'd3, `LS.s_take[1] && `LS.cv[1] && `LS.c[1].t.msz == 3'd3};
        seen[41] = `LS.cv[0] && `LS.c[0].k == K_LOAD && `LS.c[0].split && `LS.c[0].t.msz == 3'd3 && `LS.hit[0];
        bad = '0;
        for (int n = 0; n < 2; n++) begin
            // A line lies in one place
            bad[0] = bad[0] || (`TG.state[`TG.set[n]][0] != L_I && `TG.state[`TG.set[n]][1] != L_I && `TG.tag[0][`TG.set[n]] == `TG.tag[1][`TG.set[n]]);
            // A store writes only when the ICU has permitted it
            bad[1] = bad[1] || (`LS.c[n].v && `LS.c[n].k == K_WRITE && !`LS.c[n].t.senior);
            bad[2] = bad[2] || (st_v[n] && 5'(age(st_tag[n], kill.head) >> 2) >= u_int.u_icu.count && !killed(st_tag[n], kill));
        end
        bad[3] = `MU.vc > 4'd8;
        // The right of way (A38): a buffer is left for the oldest access and the walker, and it does not wait long for a port
        for (int i = 0; i < 6; i++) hold[i] = `MU.m[i].v && !`MU.m[i].move;
        bad[8] = &hold;
        bad[9] = late > 8'd24 || slow > 8'd128;       // a store without urgency goes last (A31): 35 clocks seen; the rest waits 12 at most
        bad[4] = `FE.cl_n > 5'd16;
        bad[5] = `L2.count > 6'd32;
        // What the proofs assume: one line alone uses the D-cache, and it is not there before it comes
        bad[6] = `DC.line.v && (`DC.in[0].v || `DC.in[1].v);
        if (`DC.line.v && `DC.line.op == L_FILL) begin
            bad[6] = bad[6] || !(`DC.line.st inside {L_S, L_E, L_O, L_M});
            for (int w = 0; w < 2; w++) for (int c = 0; c < 8; c++)
                bad[6] = bad[6] || (`TG.state[{3'(c), `DC.line.set[5:0]}][w] != L_I && `TG.stag[w][c][`DC.line.set[5:0]] == `DC.line.page);
        end
        // ICU and integer core, as in tb_core.sv
        bad[7] = (kill.v && !kill.all && 5'(age(kill.tag, kill.head) >> 2) >= u_int.u_icu.count) || (u_int.disp && u_int.restore) ||
                 (ldr[0].v && ldr[1].v && ldr[0].tag == ldr[1].tag) || (st_v == 2'b11 && st_tag[0] == st_tag[1]);
        for (int i = 0; i < 8; i++) begin
            for (int j = 0; j < i; j++)
                bad[7] = bad[7] || (u_int.res[i].v && u_int.res[j].v && u_int.res[i].tag == u_int.res[j].tag && u_int.res[i].own == u_int.res[j].own);
            if (u_int.res[i].v && !killed(u_int.res[i].tag, kill))
                bad[7] = bad[7] || (i < 6 ? !u_int.u_icu.rob[u_int.res[i].tag.line][u_int.res[i].tag.place].wx
                                          : !u_int.u_icu.rob[u_int.res[i].tag.line][u_int.res[i].tag.place].wm) ||
                         5'(age(u_int.res[i].tag, kill.head) >> 2) >= u_int.u_icu.count;
        end
    end

    always_ff @(posedge clk) if (tell && rst_n) begin
        // K: a miss in the first TLB of data (0) or code (1) ends with an entry of the second (1) or of the tables (2)
        if (`LS.u_tlb.done && `LS.u_tlb.st != 2'd0) $write("K %0d 0 %0d %0d\n", clock, `LS.u_tlb.st, {`LS.u_tlb.mq_lin, 12'd0});
        if (`FE.u_tlb.done && `FE.u_tlb.st != 2'd0) $write("K %0d 1 %0d %0d\n", clock, `FE.u_tlb.st, {`FE.u_tlb.mq_lin, 12'd0});
        if (u_int.disp) for (int k = 0; k < 3; k++) if (line[k].v && line[k].op != I_MULR)
            $write("D %0d %0d %0d\n", clock, {u_int.line, 2'(k)}, info.eip[k]);
        for (int p = 0; p < 3; p++) begin
            if (u_int.x_v[p]) $write("I %0d %0d\n", clock, u_int.x[p].tag);
            if (u_int.a_v[p]) $write("G %0d %0d\n", clock, u_int.a[p].tag);
            if (lsa[p].v) $write("A %0d %0d\n", clock, lsa[p].tag);
            if (lss[p].v) $write("T %0d %0d\n", clock, lss[p].tag);
            if (u_int.res[3 + p].v) $write("X %0d %0d\n", clock, u_int.res[3 + p].tag);
            if (u_int.res[p].v) $write("X %0d %0d\n", clock, u_int.res[p].tag);
        end
        for (int i = 0; i < 2; i++) begin
            if (`LS.x[i].v && `LS.x[i].k != K_WALK) $write("%s %0d %0d\n", `LS.x[i].k == K_WRITE ? "C" : "S", clock, `LS.x[i].t.tag);
            if (ldr[i].v) $write("L %0d %0d\n", clock, ldr[i].tag);
            if (ld_miss[i]) $write("M %0d %0d\n", clock, `LS.d[i].o.t.tag);
        end
    end
endmodule
