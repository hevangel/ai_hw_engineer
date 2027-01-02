// The integer core: dispatch, future file, ICU, three queues with their IEUs and AGUs, and the multiplier
// (specification 8).
module k7_int
    import k7_pkg::*;
(
    input  logic             clk, rst_n,
    // Lines from the decoders or the microcode
    input  logic             in_v,
    input  mop_t [2:0]       in,
    input  info_t            info,
    output logic             in_ready,
    input  logic             stay,              // an event is waiting
    input  logic             ev_v,
    input  exc_t             ev,
    input  logic [31:0]      ev_eip,
    output logic             disp, empty,       // a line goes into the ICU; nothing is in flight
    output logic             wrong_b,           // a wrong branch: what is younger goes away
    output dacc_t [2:0]       acc,               // for the breakpoints
    output logic             ret_start,
    output mark_t            ret_mark,
    input  logic             ls_quiet,          // all stores have left
    output logic             drain,             // a line waits for that
    input  logic [7:0][31:0] seg_base, seg_limit,
    input  logic [7:0][15:0] seg_attr,
    input  logic             pe, ac,            // protected mode; alignment counts
    input  logic [1:0]       cpl,
    input  logic [REGS-1:0][31:0] init,         // registers after reset
    // Special registers: a MacroOp in place 0 reads, a line that retires writes
    output sr_t              sr_i,
    input  logic [31:0]      sr_q,
    output logic             sr_we,
    output sr_t              sr_wi,
    output logic [31:0]      sr_d,
    // Sequencer: a test or a counter is ready
    output logic             seq_v, seq_yes,
    output logic [31:0]      seq_d,
    // The fetch has to start again at `redirect_eip`: in the clock after a wrong branch
    output logic             redirect,
    output logic [31:0]      redirect_eip,
    // An instruction could not complete. In this clock the decoders have to forget everything
    output logic             trap,
    output exc_t             trap_exc,
    output logic [31:0]      trap_eip,
    output logic             trap_soft, trap_load, sent_back,
    // Load/store unit
    input  logic [3:0]       ls_free,           // entries of LS1
    output lsd_t [2:0]       lsd,               // places, in program order
    output lsa_t [2:0]       lsa,               // addresses
    output lss_t [2:0]       lss,               // data to store
    input  res_t [1:0]       ldr,               // loaded data, in $
    input  logic [1:0]       ld_miss,           // one clock later: they were wrong and will come again
    input  exc_t [1:0]       ld_exc,            // one clock later: fault
    input  logic [1:0]       st_v,              // address and data of a store are complete, or a prefetch is done
    input  tag_t [1:0]       st_tag,
    input  exc_t [1:0]       st_exc,
    input  logic [1:0]       st_sync,           // it changes code in flight
    input  logic             re_v,              // a load that has to be done again
    input  tag_t             re_tag,
    output kill_t            kill,              // forget these
    output cl_t              kill_cl, ret_cl,   // lines of code: of the wrong branch, of the last MacroOp that retires
    output logic [2:0]       safe,              // of the oldest line: complete, and everything before, too
    output logic             old_v,
    output tag_t             old,               // the oldest incomplete MacroOp
    // Retirement
    output logic             ret_v,
    output logic [2:0]       ret, ret_st,
    output logic             ret_end,
    output logic [1:0]       ret_n,
    output logic [31:0]      ret_eip,
    output logic [4:0]       ret_line,
    output logic [REGS-1:0][31:0] arch,
    output flags_t           arch_f,
    // For the counters
    output stall_t           stall,
    output logic [2:0]       ret_br, ret_wrong, ret_taken,
    output logic             sr_rv              // a special register is read
);
    // ---- Dispatch ----
    logic [4:0]       line, head;
    logic             icu_ready, none, full;
    logic [2:0]       room, queue, wr, wx, wm;
    reg_t [2:0][2:0]  rd;
    src_t [2:0][2:0]  rs;
    fsrc_t            fs;
    ent_t [2:0]       ent;
    lsd_t [2:0]       ls;
    reg_t [2:0]       wd;
    flags_t [2:0]     fw;
    always_comb begin
        // ASSUMPTION A27: the whole line, or nothing
        in_ready = icu_ready && !stay && !(info.ser && !none) && !(info.drain && !ls_quiet) && (queue & ~room) == '0 && 4'(ls[0].v) + 4'(ls[1].v) + 4'(ls[2].v) <= ls_free;
        stall    = '0;
        if (in_v && !in_ready) stall = '{lost: !icu_ready && !full, icu: full, ser: info.ser && !none, quiet: stay || (info.drain && !ls_quiet), sched: (queue & ~room) != '0,
                                         ls: 4'(ls[0].v) + 4'(ls[1].v) + 4'(ls[2].v) > ls_free};
        drain    = in_v && info.drain;
        disp     = in_v && in_ready && (in[0].v || in[1].v || in[2].v);
        for (int k = 0; k < 3; k++) begin
            // The end of an IMUL is seen at place 1
            wx[k] = (ent[k].x && !(is_long(in[k].op) && !in[k].dv)) ||
                    (in[k].v && in[k].exc == X_NONE && in[k].op inside {I_LEA, I_MULR});
            wm[k] = ls[k].v;
            lsd[k] = ls[k];
            lsd[k].v = ls[k].v && disp;
        end
    end
    k7_idec u_idec (.mop(in), .line, .rd, .rs, .fs, .ent, .queue, .ls, .wr, .wd, .fw);

    // ---- Results ----
    res_t [7:0] res;
    res_t [1:0] ld_q;
    res_t       mul_lo, mul_hi, div_lo, div_hi;
    logic       mul_lo_v, mul_hi_v, div_busy, div_soon, div_done;
    flt_t       div_flt;
    flt_t [5:0] flt;
    kill_t      wrong_q;
    always_comb begin
        kill = wrong_q;
        kill.head = head;
        if (trap) begin kill.v = 1'b1; kill.all = 1'b1; end
    end
    always_ff @(posedge clk) begin
        ld_q <= ldr;
        for (int i = 0; i < 2; i++) ld_q[i].v <= ldr[i].v && !killed(ldr[i].tag, kill);
        if (!rst_n) for (int i = 0; i < 2; i++) ld_q[i].v <= 1'b0;
    end

    // ---- Pipes ----
    xop_t [2:0]  x, x_q;
    aop_t [2:0]  a, a_q;
    lss_t [2:0]  s, s_q;
    logic [2:0]  x_v, a_v, s_v, x_vq, a_vq, s_vq, x_void, a_void, s_void, more, wrong, is_mul, mul_start, slow_start, yes, ends;
    pred_t [2:0] pred, pred_q;
    tag_t [2:0]  x_tag;
    logic [2:0][31:0] goal, data;
    flags_t [2:0]     f;
    logic [2:0][5:1]  taken;
    for (genvar p = 0; p < 3; p++) begin : pipe
        logic long_;                            // the IEU goes on in the next clock
        assign x_tag[p]  = x[p].tag;
        assign is_mul[p] = is_long(x_q[p].op);
        k7_isched u_q (.clk, .rst_n, .kill, .room(room[p]), .in_v(disp && queue[p]), .in(ent[p]), .res, .early(ldr),
                       .miss(ld_miss), .taken(taken[p]), .taken1(taken[1]), .busy(long_), .div_busy,
                       .x_v(x_v[p]), .a_v(a_v[p]), .s_v(s_v[p]), .x(x[p]), .a(a[p]), .s(s[p]),
                       .x_void(x_void[p]), .a_void(a_void[p]), .s_void(s_void[p]));
        logic hold, first;                      // `first`: x_void belongs to this operation
        exc_t exc;
        k7_ieu u_ieu (.clk, .rst_n, .v(x_vq[p] && !is_mul[p]), .cancel((first && x_void[p]) || killed(x_q[p].tag, kill)), .x(x_q[p]),
                      .pred(pred_q[p]), .more(more[p]), .data(data[p]), .f(f[p]), .wrong(wrong[p]), .goal(goal[p]),
                      .yes(yes[p]), .exc, .cs_limit(seg_limit[1]), .sreg(p == 0 ? sr_q : '0), .cpl);
        k7_agu u_agu (.clk, .rst_n, .v(a_vq[p]), .void_(a_void[p]), .a(a_q[p]), .base(seg_base), .limit(seg_limit), .attr(seg_attr), .pe, .ac, .kill, .lin(lsa[p]), .acc(acc[p]),
                      .lea(res[3 + p]), .flt(flt[3 + p]));
        assign hold  = more[p] && !(first && x_void[p]) && !killed(x_q[p].tag, kill);
        assign long_ = more[p];
        always_ff @(posedge clk) begin
            x_vq[p] <= x_v[p] || hold;
            first   <= x_v[p];
            a_vq[p] <= a_v[p]; s_vq[p] <= s_v[p];
            if (!hold) begin x_q[p] <= x[p]; pred_q[p] <= pred[p]; end
            a_q[p] <= a[p]; s_q[p] <= s[p];
            if (!rst_n) begin x_vq[p] <= 1'b0; a_vq[p] <= 1'b0; s_vq[p] <= 1'b0; end
        end
        // An operation of the IEU ends in this clock
        assign ends[p] = x_vq[p] && !is_mul[p] && !more[p] && !(first && x_void[p]);
        always_comb begin
            res[p] = '0;
            res[p].v = ends[p]; res[p].tag = x_q[p].tag; res[p].dv = x_q[p].dv; res[p].d = x_q[p].d; res[p].data = data[p];
            res[p].fw = x_q[p].fw; res[p].f = f[p];
            if (p == 0 && mul_lo_v) res[p] = mul_lo;
            if (p == 1 && mul_hi_v) res[p] = mul_hi;
            if (p == 0 && div_done) res[p] = div_lo;
            if (p == 1 && div_done) res[p] = div_hi;
            flt[p] = '{v: ends[p] && exc != X_NONE && !killed(x_q[p].tag, kill), tag: x_q[p].tag, exc: exc};
            if (p == 0 && div_done) flt[p] = div_flt;
            lss[p] = s_q[p];
            lss[p].v = s_vq[p] && !s_void[p] && !killed(s_q[p].tag, kill);
            if (ends[p] && x_q[p].st) lss[p] = '{v: !killed(x_q[p].tag, kill), tag: x_q[p].tag, data: data[p]};
        end
        assign mul_start[p]  = x_v[p] && x[p].op inside {I_MUL, I_IMUL};
        assign slow_start[p] = x_v[p] && x[p].op inside {I_RCL, I_RCR} && x[p].ssz;
        always_ff @(posedge clk) begin
            taken[p] <= taken[p] >> 1;
            if (slow_start[p]) taken[p][4] <= 1'b1;
            if (p < 2 && div_soon) taken[p][5] <= 1'b1;
            if (p == 0 && mul_start[0] && x[0].dv) taken[p][x[0].sz == 2'd2 ? 3 : 2] <= 1'b1;
            if (p == 1 && mul_start[0]) taken[p][x[0].sz == 2'd2 ? 3 : 2] <= 1'b1;
            if (!rst_n) taken[p] <= '0;
        end
    end
    k7_imul u_mul (.clk, .rst_n, .v(x_vq[0] && x_q[0].op inside {I_MUL, I_IMUL}), .void_(x_void[0]), .x(x_q[0]), .kill, .lo_v(mul_lo_v), .hi_v(mul_hi_v),
                   .lo(mul_lo), .hi(mul_hi));
    k7_idiv u_div (.clk, .rst_n, .v(x_vq[0] && x_q[0].op inside {I_DIV, I_IDIV}), .void_(x_void[0]), .x(x_q[0]), .kill, .busy(div_busy),
                   .soon(div_soon), .done(div_done), .lo(div_lo), .hi(div_hi), .flt(div_flt));
    assign sr_i = x_q[0].imm[6:0];
    assign sr_rv = x_vq[0] && x_q[0].op == I_RSR;
    always_comb begin
        seq_v = 1'b0; seq_yes = 1'b0; seq_d = '0;
        for (int p = 0; p < 3; p++) if (ends[p] && to_seq(x_q[p].op) && !killed(x_q[p].tag, kill)) begin
            seq_v = 1'b1; seq_yes = yes[p]; seq_d = data[p];
        end
    end
    always_comb
        for (int i = 0; i < 2; i++) begin
            res[6 + i] = ld_q[i];
            res[6 + i].v = ld_q[i].v && !ld_miss[i];
        end

    // ---- Wrong branches: the oldest one ----
    logic        w_v;
    tag_t        w_tag;
    logic [31:0] w_goal;
    always_comb begin
        w_v = 1'b0; w_tag = '0; w_goal = '0;
        for (int p = 0; p < 3; p++)
            if (res[p].v && x_vq[p] && !is_mul[p] && wrong[p] && !killed(x_q[p].tag, kill) &&
                    (!w_v || age(x_q[p].tag, head) < age(w_tag, head))) begin
                w_v = 1'b1; w_tag = x_q[p].tag; w_goal = goal[p];
            end
    end
    always_ff @(posedge clk) begin
        wrong_q <= '{v: w_v, all: 1'b0, tag: w_tag, head: '0};
        redirect_eip <= w_goal;
        if (!rst_n) wrong_q.v <= 1'b0;
    end
    assign redirect = wrong_q.v && !trap;
    assign wrong_b  = wrong_q.v;

    // ---- Registers and retirement ----
    logic             restore;
    logic [2:0]       ret_dv;
    reg_t [2:0]       ret_d;
    logic [2:0][31:0] ret_val;
    flags_t [2:0]     ret_fw, ret_f;
    k7_ffile u_ff (.clk, .rst_n, .init, .rd, .rs, .fs, .disp, .line, .wr, .wd, .fw, .res, .ret, .ret_dv, .ret_d, .ret_val, .ret_fw, .ret_f,
                   .restore, .arch, .arch_f);
    k7_icu u_icu (.clk, .rst_n, .ready(icu_ready), .line, .disp, .mop(in), .wx, .wm, .wr, .wd, .fw, .info, .res, .ld_exc, .wf('0), .fdone('0),
                  .st_v, .st_tag, .st_exc, .st_sync, .re_v, .re_tag, .flt, .ret_end, .ret_n, .ret_sr(sr_we), .ret_sr_i(sr_wi), .ret_sr_d(sr_d), .trap_soft, .trap_load, .sent_back, .empty(none), .settled(empty), .full, .ret_br, .ret_wrong, .ret_taken, .ret_start, .ret_mark, .ev_v, .ev, .ev_eip, .kill_cl, .ret_cl, .safe, .old_v, .old,
                  .br_tag(x_tag), .br_pred(pred), .kill(wrong_q), .kill_eip(redirect_eip), .head,
                  .ret_v, .ret, .ret_dv, .ret_st, .ret_d, .ret_val, .ret_fw, .ret_f, .ret_eip, .restore, .trap, .trap_exc, .trap_eip);
    assign ret_line = head;
endmodule
