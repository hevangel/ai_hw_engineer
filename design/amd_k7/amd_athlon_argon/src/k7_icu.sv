// Instruction control unit: 24 lines of three MacroOps, retirement in order, recovery (specification 8.4).
module k7_icu
    import k7_pkg::*;
(
    input  logic              clk, rst_n,
    // Dispatch
    output logic              ready,            // a line is free and no recovery is going on
    output logic [4:0]        line,             // the next one
    input  logic              disp,
    input  mop_t [2:0]        mop,
    input  logic [2:0]        wx, wm, wf,       // wait for a result of the pipe, for the load/store unit, for the floating-point unit
    input  logic [2:0]        wr,
    input  reg_t [2:0]        wd,
    input  flags_t [2:0]      fw,
    input  info_t             info,
    // Results as in the future file; stores and prefetches; faults of loads (with results 6 and 7) and stores
    input  res_t [7:0]        res,
    input  exc_t [1:0]        ld_exc,
    input  logic [1:0]        st_v,
    input  tag_t [1:0]        st_tag,
    input  exc_t [1:0]        st_exc,
    input  logic [1:0]        st_sync,          // the store changes code in flight: stop behind it
    input  logic              re_v,             // this load is to be done again (specification 9.10)
    input  tag_t              re_tag,
    input  fdone_t [2:0]      fdone,            // from the floating-point unit: complete; stop behind it; it stores nothing
    input  flt_t [5:0]        flt,              // MacroOps that cannot complete: divider and IEUs, AGUs
    // Predictions for the branches that the queues pick
    input  tag_t [2:0]        br_tag,
    output pred_t [2:0]       br_pred,
    // Wrong branches
    input  kill_t             kill,             // in the clock after E
    input  logic [31:0]       kill_eip,         // where the branch really goes
    output logic [4:0]        head,
    output cl_t               kill_cl,          // line of code of the wrong branch
    // The oldest line: complete MacroOps with nothing incomplete before them, and the first incomplete one
    output logic [2:0]        safe,
    output logic              old_v,
    output tag_t              old,
    // Retirement
    output logic              ret_v,
    output logic [2:0]        ret, ret_dv, ret_st,
    output reg_t [2:0]        ret_d,
    output logic [2:0][31:0]  ret_val,
    output flags_t [2:0]      ret_fw, ret_f,
    output logic [31:0]       ret_eip,          // of the instruction behind the last one that retires
    output logic              ret_end,          // an instruction, or an element of a string, is complete
    output logic [1:0]        ret_n,            // instructions that are complete; an element of a string is none, except the last
    output logic              ret_start,        // that was the start of a handler
    output mark_t             ret_mark,
    output logic              ret_sr,           // special register
    output sr_t               ret_sr_i,
    output logic [31:0]       ret_sr_d,
    output cl_t               ret_cl,           // line of code of the last one that retires
    output logic              restore,
    // An event in place of a line (specification 8.14)
    input  logic              ev_v,
    input  exc_t              ev,
    input  logic [31:0]       ev_eip,
    output logic              trap,
    output exc_t              trap_exc,
    output logic [31:0]       trap_eip,
    output logic              trap_soft,        // it is no exception yet: again, element by element
    output logic              trap_load,        // microcode again, because of the order of loads
    output logic              sent_back,        // the instruction at trap_eip had begun. Without an exception it begins again
    output logic              empty, settled,   // settled: and no recovery is going on or begins
    output logic              full,             // all lines are used
    output logic [2:0]        ret_br, ret_wrong, ret_taken    // for the counters: branches; they were predicted wrongly; taken
);
    typedef struct packed {
        logic        v, wx, wm, wf, sync, nost, sr, br, wrong;
        exc_t        exc;
        logic        dv;
        reg_t        d;
        logic        st;
        flags_t      fw;
    } place_t;
    typedef struct packed {
        logic [2:0][31:0] eip;
        logic [2:0][3:0]  len;
        cl_t [2:0]        cl;
        logic [2:0]       taken;
        logic [31:0]      target;
        logic             atom, mid, multi, start;       // microcode
        mark_t            mark;
        sr_t              sr_i;
    } path_t;
    place_t [LINES-1:0][2:0]       rob;
    logic   [LINES-1:0][2:0][31:0] val;
    flags_t [LINES-1:0][2:0]       flg;
    path_t                         way [LINES];
    logic [4:0] count;
    logic       recover;
    logic       late;                           // a line of an instruction that is not complete has changed code in flight

    function automatic logic [31:0] after(path_t w, logic [1:0] p);
        return w.eip[p] + 32'(w.len[p]);
    endfunction
    // A taken branch in front of another place goes to that place
    function automatic logic [31:0] goal(path_t w, logic [1:0] p);
        logic later;
        later = 1'b0;
        for (int i = 1; i < 3; i++) if (i > 32'(p)) later = later || w.taken[i];
        return later ? w.eip[p + 2'd1] : w.target;
    endfunction
    always_comb
        for (int i = 0; i < 3; i++) begin
            path_t w;
            w = way[br_tag[i].line];
            br_pred[i] = '{next: after(w, br_tag[i].place), taken: w.taken[br_tag[i].place], target: goal(w, br_tag[i].place)};
        end

    // ---- Retirement ----
    place_t [2:0] h;
    path_t        hw;
    logic         go, sync, began;
    always_comb begin
        h  = rob[head];
        sync = late;
        hw = way[head];
        go = 1'b1; ret = '0; trap = 1'b0; trap_exc = X_NONE; trap_eip = hw.eip[0]; ret_eip = hw.eip[0];
        began = 1'b0; ret_cl = hw.cl[0]; old_v = 1'b0; old = '{line: head, place: 2'd0};
        for (int k = 0; k < 3; k++) if (h[k].v && go) begin
            if (h[k].exc != X_NONE) begin
                trap = 1'b1; trap_exc = h[k].exc; trap_eip = hw.eip[k]; go = 1'b0; began = 1'b1;
            end else if (h[k].wx || h[k].wm || h[k].wf) begin
                go = 1'b0; old_v = 1'b1; old.place = 2'(k);
            end else begin
                ret[k]  = 1'b1;
                ret_eip = hw.taken[k] ? goal(hw, 2'(k)) : after(hw, 2'(k));
                ret_cl  = hw.cl[k];
                sync = sync || h[k].sync;
                if (h[k].sync && !hw.atom) begin trap = 1'b1; trap_exc = X_SYNC; trap_eip = after(hw, 2'(k)); go = 1'b0; end
            end
        end
        // In the clock after a wrong branch its line still has the places that will be removed
        if (count == 5'd0 || (kill.v && kill.tag.line == head)) begin
            go = 1'b0; trap = 1'b0; ret = '0; old_v = 1'b0;
        end
        // A line of microcode retires as a whole. Behind a store into code the instruction is completed first
        trap_soft = trap && hw.multi && trap_exc != X_SYNC;
        trap_load = trap && hw.atom && trap_exc == X_SYNC;
        if (trap_soft) trap_exc = X_SYNC;
        sent_back = trap && began;
        if (hw.atom && !go) ret = '0;
        if (go && hw.atom && !hw.mid && sync) begin trap = 1'b1; trap_exc = X_SYNC; trap_eip = ret_eip; end
        safe  = ret;
        for (int k = 0; k < 3; k++) if (h[k].nost) safe[k] = 1'b0;
        ret_start = hw.start; ret_mark = hw.mark;
        ret_v = go || trap;
        if (!ret_v) ret = '0;
        if (ev_v) begin trap = 1'b1; trap_exc = ev; trap_eip = ev_eip; end
        ret_end = ret != '0 && !hw.mid;
        ret_n   = hw.atom ? 2'(ret_end && !hw.start && (hw.len[0] != '0 || (ret & hw.taken) != '0)) : 2'(ret[0]) + 2'(ret[1]) + 2'(ret[2]);
        ret_sr = 1'b0; ret_sr_i = hw.sr_i; ret_sr_d = '0;
        for (int k = 0; k < 3; k++) if (ret[k] && h[k].sr) begin ret_sr = 1'b1; ret_sr_d = val[head][k]; end
        for (int k = 0; k < 3; k++) begin
            ret_br[k] = ret[k] && h[k].br; ret_wrong[k] = h[k].wrong; ret_taken[k] = hw.taken[k];
            ret_dv[k] = h[k].dv; ret_st[k] = h[k].st && !h[k].nost; ret_d[k] = h[k].d; ret_fw[k] = h[k].fw;
            ret_val[k] = val[head][k]; ret_f[k] = flg[head][k];
        end
    end

    assign kill_cl = way[kill.tag.line].cl[kill.tag.place];

    // ---- State ----
    logic [5:0] sum;
    logic [6:0] kill_age;
    assign sum      = {1'b0, head} + {1'b0, count};
    assign line     = sum >= 6'(LINES) ? 5'(sum - 6'(LINES)) : sum[4:0];
    // ASSUMPTION A23: nothing is dispatched until everything up to the wrong branch has retired
    assign ready    = count != 5'(LINES) && !recover && !kill.v && !trap;
    assign restore  = recover && count == 5'd0;
    assign empty    = count == 5'd0;
    assign full     = count == 5'(LINES);
    assign settled  = empty && !recover && !kill.v;
    assign kill_age = age(kill.tag, head);

    always_ff @(posedge clk) begin
        if (disp) begin
            for (int k = 0; k < 3; k++) begin
                rob[line][k] <= '{v: mop[k].v, wx: wx[k], wm: wm[k], wf: wf[k], nost: 1'b0, exc: mop[k].exc, dv: wr[k], d: wd[k],
                                  st: mop[k].st && mop[k].exc == X_NONE, fw: fw[k], sync: 1'b0, sr: mop[k].op == I_WSR,
                                  br: mop[k].op inside {I_JMP, I_JMPR, I_JCC, I_JCX, I_JCCR, I_JMPF}, wrong: 1'b0};
            end
            way[line] <= '{eip: info.eip, len: info.len, cl: info.cl, taken: info.taken, target: info.target,
                           atom: info.atom, mid: info.mid, multi: info.multi, start: info.start, mark: info.mark, sr_i: '0};
            for (int k = 0; k < 3; k++) if (mop[k].v && mop[k].op == I_WSR) way[line].sr_i <= mop[k].imm[6:0];
        end
        for (int i = 0; i < 8; i++) if (res[i].v) begin
            if (i < 6) rob[res[i].tag.line][res[i].tag.place].wx <= 1'b0;
            else begin
                // What also stores is complete with its store
                if (!rob[res[i].tag.line][res[i].tag.place].st) rob[res[i].tag.line][res[i].tag.place].wm <= 1'b0;
                if (ld_exc[i & 1] != X_NONE) rob[res[i].tag.line][res[i].tag.place].exc <= ld_exc[i & 1];
            end
            if (!res[i].own) val[res[i].tag.line][res[i].tag.place] <= res[i].data;
            if (i < 3) flg[res[i].tag.line][res[i].tag.place] <= res[i].f;
        end
        for (int i = 0; i < 2; i++) if (st_v[i]) begin
            rob[st_tag[i].line][st_tag[i].place].wm <= 1'b0;
            if (st_exc[i] != X_NONE) rob[st_tag[i].line][st_tag[i].place].exc <= st_exc[i];
            if (st_sync[i]) rob[st_tag[i].line][st_tag[i].place].sync <= 1'b1;
        end
        for (int i = 0; i < 3; i++) if (fdone[i].v) begin
            rob[fdone[i].tag.line][fdone[i].tag.place].wf <= 1'b0;
            if (fdone[i].stop) rob[fdone[i].tag.line][fdone[i].tag.place].sync <= 1'b1;
            if (fdone[i].nost) rob[fdone[i].tag.line][fdone[i].tag.place].nost <= 1'b1;
        end
        for (int i = 0; i < 6; i++) if (flt[i].v) rob[flt[i].tag.line][flt[i].tag.place].exc <= flt[i].exc;
        if (re_v) rob[re_tag.line][re_tag.place].exc <= X_SYNC;
        if (kill.v)
            for (int k = 0; k < 3; k++) if (2'(k) > kill.tag.place) rob[kill.tag.line][k].v <= 1'b0;
        if (kill.v) begin
            rob[kill.tag.line][kill.tag.place].wrong <= 1'b1;
            way[kill.tag.line].target <= kill_eip;
            for (int k = 0; k < 3; k++) if (2'(k) >= kill.tag.place) way[kill.tag.line].taken[k] <= 2'(k) == kill.tag.place;
        end

        count <= (kill.v ? kill_age[6:2] + 5'd1 : count + 5'(disp)) - 5'(ret_v);
        if (ret_v) head <= line_inc(head);
        if (ret_v) late <= go && hw.mid && sync;
        if (restore) recover <= 1'b0;
        if (kill.v) recover <= 1'b1;
        if (trap) begin count <= '0; recover <= 1'b1; end
        if (!rst_n) begin head <= '0; count <= '0; recover <= 1'b0; late <= 1'b0; end
    end

`ifdef FORMAL
    // Part 0 proves the positions, parts 2 to 6 assume them and prove the contents, part 1 assumes all and proves the rules
`ifndef F_PART
 `define F_PART 0
`endif
`define F_INV(x) if (`F_PART == 0) assert (x); else assume (x);
`define F_CONT(n, x) if (`F_PART == n) assert (x); else if (`F_PART == 1) assume (x);
`define F_RULE(x) if (`F_PART == 1) assert (x);
    // Two arbitrary MacroOps. Each retires only when it is complete, not after its removal, and in program order
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    tag_t [1:0]  f_t;
    logic [1:0]  g_v, g_x, g_m, g_f, g_e, g_s;  // in flight; wait for a result; for the load/store unit; for the FPU; exception; stop behind it
    logic        f_late;                        // the line before was not the last of its instruction, and it or one before it had changed code
    logic        g_first;                       // 0 came before 1
    logic [1:0][31:0] g_eip;
    function automatic logic inside_(logic [4:0] l);        // the line is occupied
        return 5'(age('{line: l, place: 2'd0}, head) >> 2) < count;
    endfunction
    always_comb begin                           // tb_core.sv checks what is assumed here
        assume (!ev_v || (settled && ev != X_NONE));            // k7_event.sv proves it
        assume (!disp || (ready && (mop[0].v || mop[1].v || mop[2].v)));
        assume (!kill.v || (!kill.all && inside_(kill.tag.line) && kill.tag.place != 2'd3 && kill.tag.line < 5'(LINES)));
        for (int i = 0; i < 8; i++) assume (!res[i].v || (res[i].tag.line < 5'(LINES) && res[i].tag.place != 2'd3 &&
                                                          (inside_(res[i].tag.line) || kill.v)));
        for (int i = 0; i < 6; i++) assume (!flt[i].v || (flt[i].exc != X_NONE && flt[i].tag.line < 5'(LINES) && flt[i].tag.place != 2'd3 &&
                                                          (inside_(flt[i].tag.line) || kill.v)));
        for (int i = 0; i < 3; i++) assume (!fdone[i].v || (fdone[i].tag.line < 5'(LINES) && fdone[i].tag.place != 2'd3 &&
                                                            (inside_(fdone[i].tag.line) || kill.v)));
        // A load that has just come: an older one is on its way, so it does not retire
        assume (!re_v || (re_tag.line < 5'(LINES) && re_tag.place != 2'd3 && inside_(re_tag.line) && !(head == re_tag.line && ret[re_tag.place])));
        for (int i = 0; i < 2; i++) assume (!st_v[i] || (st_tag[i].line < 5'(LINES) && st_tag[i].place != 2'd3 &&
                                                         (inside_(st_tag[i].line) || kill.v)));
    end
    always_ff @(posedge clk) begin
        for (int n = 0; n < 2; n++) begin
            for (int i = 0; i < 8; i++) if (res[i].v && res[i].tag == f_t[n]) begin
                if (i < 6) g_x[n] <= 1'b0;
                else begin
                    if (!rob[f_t[n].line][f_t[n].place].st) g_m[n] <= 1'b0;
                    if (ld_exc[i & 1] != X_NONE) g_e[n] <= 1'b1;
                end
            end
            for (int i = 0; i < 2; i++) if (st_v[i] && st_tag[i] == f_t[n]) begin
                g_m[n] <= 1'b0;
                if (st_exc[i] != X_NONE) g_e[n] <= 1'b1;
                if (st_sync[i]) g_s[n] <= 1'b1;
            end
            for (int i = 0; i < 3; i++) if (fdone[i].v && fdone[i].tag == f_t[n]) begin
                g_f[n] <= 1'b0;
                if (fdone[i].stop) g_s[n] <= 1'b1;
            end
            for (int i = 0; i < 6; i++) if (flt[i].v && flt[i].tag == f_t[n]) g_e[n] <= 1'b1;
            if (re_v && re_tag == f_t[n]) g_e[n] <= 1'b1;
            if (disp && line == f_t[n].line) begin
                g_v[n] <= mop[f_t[n].place].v; g_x[n] <= wx[f_t[n].place]; g_m[n] <= wm[f_t[n].place]; g_f[n] <= wf[f_t[n].place]; g_s[n] <= 1'b0;
                g_e[n] <= mop[f_t[n].place].exc != X_NONE; g_eip[n] <= info.eip[f_t[n].place];
            end
            if (trap || (kill.v && age(f_t[n], head) > age(kill.tag, head)) || (ret_v && head == f_t[n].line)) g_v[n] <= 1'b0;
        end
        if (disp && line == f_t[1].line) g_first <= f_t[0].line == line ? f_t[0].place < f_t[1].place : g_v[0];
        else if (disp && line == f_t[0].line) g_first <= 1'b0;
        if (!rst_n) begin
            g_v <= '0;
            for (int n = 0; n < 2; n++) f_t[n] <= '{line: br_tag[n].line < 5'(LINES) ? br_tag[n].line : 5'd0,
                                                    place: br_tag[n].place != 2'd3 ? br_tag[n].place : 2'd0};
        end
    end
    always_comb if (past) begin
        `F_INV (head < 5'(LINES) && count <= 5'(LINES) && line < 5'(LINES))
        for (int n = 0; n < 2; n++) begin
            `F_INV (f_t[n].line < 5'(LINES) && f_t[n].place != 2'd3)
            if (g_v[n]) `F_INV (inside_(f_t[n].line))
            if (inside_(f_t[n].line)) `F_INV (rob[f_t[n].line][f_t[n].place].v == g_v[n])
            if (g_v[n]) begin
                `F_CONT(3, rob[f_t[n].line][f_t[n].place].wx == g_x[n])
                `F_CONT(7, rob[f_t[n].line][f_t[n].place].wm == g_m[n])
                `F_CONT(8, rob[f_t[n].line][f_t[n].place].wf == g_f[n])
                `F_CONT(4, (rob[f_t[n].line][f_t[n].place].exc != X_NONE) == g_e[n])
                `F_CONT(5, rob[f_t[n].line][f_t[n].place].sync == g_s[n])
                `F_CONT(6, way[f_t[n].line].eip[f_t[n].place] == g_eip[n])
            end
            // The rules
            if (head == f_t[n].line && ret[f_t[n].place]) `F_RULE(g_v[n] && !g_x[n] && !g_m[n] && !g_f[n] && !g_e[n])
            if (kill.v && age(f_t[n], head) > age(kill.tag, head) && head == f_t[n].line) `F_RULE(!ret[f_t[n].place])
            if (head == f_t[n].line && g_v[n] && ret_v && !ret[f_t[n].place]) `F_RULE(trap)
            // Behind a store that changes code nothing retires, and the fetch starts again; microcode completes its instruction before
            if (head == f_t[n].line && ret[f_t[n].place] && g_s[n]) `F_RULE((hw.atom && hw.mid) || (trap && trap_exc == X_SYNC))
            if (trap && !hw.atom && trap_exc != X_SYNC && head == f_t[n].line && g_v[n] && trap_eip == g_eip[n] && !ret[f_t[n].place] &&
                (f_t[n].place == 2'd0 || ret[f_t[n].place - 2'd1])) `F_RULE(g_e[n])
        end
        if (g_v == 2'b11 && g_first) begin
            `F_INV (age(f_t[0], head) < age(f_t[1], head))
            if (head == f_t[1].line && ret[f_t[1].place]) `F_RULE(head == f_t[0].line && ret[f_t[0].place] && (!g_s[0] || hw.atom))
        end
        if (g_v == 2'b11 && !g_first) `F_INV (age(f_t[0], head) >= age(f_t[1], head))
        if (trap || recover || kill.v) `F_RULE(!disp)
        // A line whose places are all complete does not wait
        if (count != 5'd0 && !kill.v && !(h[0].v && (h[0].wx || h[0].wm || h[0].wf)) && !(h[1].v && (h[1].wx || h[1].wm || h[1].wf)) &&
            !(h[2].v && (h[2].wx || h[2].wm || h[2].wf))) `F_RULE(ret_v)
        if (restore) `F_RULE(count == 5'd0)
        if (ev_v) `F_RULE(trap && trap_exc == ev && trap_eip == ev_eip && ret == '0)
        // Microcode: a line retires as a whole or leaves nothing; what it changed in the code of others is not forgotten
        if (ret_v && hw.atom && ret != '0) `F_RULE(ret == {h[2].v, h[1].v, h[0].v} && (h[0].exc == X_NONE || !h[0].v))
        if (ret_v && hw.atom && ret == '0) `F_RULE(trap || !(h[0].v || h[1].v || h[2].v))
        if (f_late) `F_CONT(2, late)
        if (ret_v && hw.atom && !hw.mid && ret != '0 && (late || |{h[2].v && h[2].sync, h[1].v && h[1].sync, h[0].v && h[0].sync}))
            `F_RULE(trap && trap_exc == X_SYNC && !trap_soft)
        if (ret_end) `F_RULE(ret != '0 && !hw.mid)
    end
    always_ff @(posedge clk)
        if (!rst_n || trap) f_late <= 1'b0;
        else if (ret_v) f_late <= hw.mid && (f_late || |{ret[2] && h[2].sync, ret[1] && h[1].sync, ret[0] && h[0].sync});
    (* keep *) logic cov;                       // a place retires in front of one that faults, after a wrong branch
    logic f_killed;
    always_ff @(posedge clk) f_killed <= rst_n && (f_killed || kill.v);
    assign cov = past && f_killed && trap && ret == 3'b001 && !recover;
`endif
endmodule
