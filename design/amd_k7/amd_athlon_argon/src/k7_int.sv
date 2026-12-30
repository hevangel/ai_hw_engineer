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
    input  logic [7:0][31:0] seg_base,
    // The fetch has to start again at `redirect_eip`: in the clock after a wrong branch
    output logic             redirect,
    output logic [31:0]      redirect_eip,
    // An instruction could not complete. In this clock the decoders have to forget everything
    output logic             trap,
    output exc_t             trap_exc,
    output logic [31:0]      trap_eip,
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
    output logic [31:0]      ret_eip,
    output logic [4:0]       ret_line,
    output logic [REGS-1:0][31:0] arch,
    output flags_t           arch_f
);
    // ---- Dispatch ----
    logic [4:0]       line, head;
    logic             icu_ready, disp;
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
        in_ready = icu_ready && (queue & ~room) == '0 && 4'(ls[0].v) + 4'(ls[1].v) + 4'(ls[2].v) <= ls_free;
        disp     = in_v && in_ready && (in[0].v || in[1].v || in[2].v);
        for (int k = 0; k < 3; k++) begin
            // The end of an IMUL is seen at place 1
            wx[k] = (ent[k].x && !(in[k].op inside {I_MUL, I_IMUL} && !in[k].dv)) ||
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
    res_t       mul_lo, mul_hi;
    logic       mul_lo_v, mul_hi_v;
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
    logic [2:0]  x_v, a_v, s_v, x_vq, a_vq, s_vq, x_void, a_void, s_void, more, wrong, is_mul, mul_start, slow_start;
    pred_t [2:0] pred, pred_q;
    tag_t [2:0]  x_tag;
    logic [2:0][31:0] goal, data;
    flags_t [2:0]     f;
    logic [2:0][5:1]  taken;
    for (genvar p = 0; p < 3; p++) begin : pipe
        logic long_;                            // the IEU goes on in the next clock
        assign x_tag[p]  = x[p].tag;
        assign is_mul[p] = x_q[p].op inside {I_MUL, I_IMUL};
        k7_isched u_q (.clk, .rst_n, .kill, .room(room[p]), .in_v(disp && queue[p]), .in(ent[p]), .res, .early(ldr),
                       .miss(ld_miss), .taken(taken[p]), .taken1(taken[1]), .busy(long_),
                       .x_v(x_v[p]), .a_v(a_v[p]), .s_v(s_v[p]), .x(x[p]), .a(a[p]), .s(s[p]),
                       .x_void(x_void[p]), .a_void(a_void[p]), .s_void(s_void[p]));
        logic hold, first;                      // `first`: x_void belongs to this operation
        k7_ieu u_ieu (.clk, .rst_n, .v(x_vq[p] && !is_mul[p]), .cancel((first && x_void[p]) || killed(x_q[p].tag, kill)), .x(x_q[p]),
                      .pred(pred_q[p]), .more(more[p]), .data(data[p]), .f(f[p]), .wrong(wrong[p]), .goal(goal[p]));
        k7_agu u_agu (.clk, .rst_n, .v(a_vq[p]), .void_(a_void[p]), .a(a_q[p]), .base(seg_base), .kill, .lin(lsa[p]),
                      .lea(res[3 + p]));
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
        logic ends;                             // an operation of the IEU ends in this clock
        assign ends = x_vq[p] && !is_mul[p] && !more[p] && !(first && x_void[p]);
        always_comb begin
            res[p] = '0;
            res[p].v = ends; res[p].tag = x_q[p].tag; res[p].dv = x_q[p].dv; res[p].d = x_q[p].d; res[p].data = data[p];
            res[p].fw = x_q[p].fw; res[p].f = f[p];
            if (p == 0 && mul_lo_v) res[p] = mul_lo;
            if (p == 1 && mul_hi_v) res[p] = mul_hi;
            lss[p] = s_q[p];
            lss[p].v = s_vq[p] && !s_void[p] && !killed(s_q[p].tag, kill);
            if (ends && x_q[p].st) lss[p] = '{v: !killed(x_q[p].tag, kill), tag: x_q[p].tag, data: data[p]};
        end
        assign mul_start[p]  = x_v[p] && x[p].op inside {I_MUL, I_IMUL};
        assign slow_start[p] = x_v[p] && x[p].op inside {I_RCL, I_RCR} && x[p].ssz;
        always_ff @(posedge clk) begin
            taken[p] <= taken[p] >> 1;
            if (slow_start[p]) taken[p][4] <= 1'b1;
            if (p == 0 && mul_start[0] && x[0].dv) taken[p][x[0].sz == 2'd2 ? 3 : 2] <= 1'b1;
            if (p == 1 && mul_start[0]) taken[p][x[0].sz == 2'd2 ? 3 : 2] <= 1'b1;
            if (!rst_n) taken[p] <= '0;
        end
    end
    k7_imul u_mul (.clk, .rst_n, .v(x_vq[0] && is_mul[0]), .void_(x_void[0]), .x(x_q[0]), .kill, .lo_v(mul_lo_v), .hi_v(mul_hi_v),
                   .lo(mul_lo), .hi(mul_hi));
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

    // ---- Registers and retirement ----
    logic             restore;
    logic [2:0]       ret_dv;
    reg_t [2:0]       ret_d;
    logic [2:0][31:0] ret_val;
    flags_t [2:0]     ret_fw, ret_f;
    k7_ffile u_ff (.clk, .rst_n, .rd, .rs, .fs, .disp, .line, .wr, .wd, .fw, .res, .ret, .ret_dv, .ret_d, .ret_val, .ret_fw, .ret_f,
                   .restore, .arch, .arch_f);
    k7_icu u_icu (.clk, .rst_n, .ready(icu_ready), .line, .disp, .mop(in), .wx, .wm, .wr, .wd, .fw, .info, .res, .ld_exc,
                  .st_v, .st_tag, .st_exc, .st_sync, .re_v, .re_tag, .kill_cl, .ret_cl, .safe, .old_v, .old,
                  .br_tag(x_tag), .br_pred(pred), .kill(wrong_q), .kill_eip(redirect_eip), .head,
                  .ret_v, .ret, .ret_dv, .ret_st, .ret_d, .ret_val, .ret_fw, .ret_f, .ret_eip, .restore, .trap, .trap_exc, .trap_eip);
    assign ret_line = head;
endmodule
