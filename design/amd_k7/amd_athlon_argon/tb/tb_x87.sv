// Bench of the floating-point unit: with the decoders EDEC in front of it, and the ICU, which retires and recovers.
// The C++ side writes the program, and stands for the load/store unit and the branches.
module tb_x87
    import k7_pkg::*;
(
    input  logic             clk, rst_n,
    // A line: nothing, an instruction for EDEC, a branch, or a MacroOp of microcode
    input  logic             in_v, in_atom,
    input  logic [2:0]       p_v, p_br, p_raw,
    input  logic [2:0][7:0]  p_op, p_m,
    input  logic [2:0][31:0] p_eip,
    input  logic [2:0][7:0]  r_fop,
    input  logic [2:0][2:0]  r_pipe, r_msz,
    input  logic [2:0]       r_ld, r_st, r_dv, r_av, r_bv, r_push,
    input  logic [2:0][1:0]  r_pop,
    input  logic [2:0][3:0]  r_d, r_a, r_b,
    output logic             ready, empty,
    output logic [4:0]       line,
    output logic [2:0]       is_fp, is_ld, is_st,
    // Memory
    input  logic [1:0]       ld_v, miss,
    input  logic [1:0][6:0]  ld_tag,
    input  logic [1:0][63:0] ld_d,
    output logic             sd_v,
    output logic [6:0]       sd_tag,
    output logic [63:0]      sd,
    input  logic             st_v,
    input  logic [6:0]       st_tag,
    // Branches: complete; one clock later, it was wrong
    input  logic             br_v, wrong_v,
    input  logic [6:0]       br_tag, wrong_tag,
    // Results
    output logic [2:0]       done_v,
    output logic [2:0][6:0]  done_tag,
    output logic [2:0]       ret, ret_st,
    output logic             trap,
    output logic [4:0]       trap_exc,
    output logic [31:0]      trap_eip,
    output logic [15:0]      cw, sw,
    output logic [7:0]       emp,
    output logic [7:0][79:0] r,                 // R0 to R7
    output logic             full,              // no place in the scheduler
    output logic             clash,             // two results for one bus
    output logic             rough, late        // a register has bits that the 80-bit format has not; the unit still works on the last result
);
    mop_t [2:0]  dec, mop;
    dec_t [2:0]  d;
    mode_t       mode;
    info_t       info;
    logic [2:0]  wx, wm, wf;
    logic        icu_ready, fpu_ready, restore, disp;
    logic [4:0]  head;
    res_t [7:0]  res;
    res_t [1:0]  ldr, ld_q;
    kill_t       kill, wrong;
    fdone_t [2:0] done;
    lsf_t        lsf;
    fcw_t        cw_;
    exc_t        exc;
    assign mode = '{d32: 1'b1, ss32: 1'b1, pe: 1'b1, default: '0};
    for (genvar k = 0; k < 3; k++) begin : pos
        always_comb begin
            d[k] = '0;
            d[k].v = p_v[k]; d[k].op = p_op[k]; d[k].m = p_m[k]; d[k].d32 = 1'b1; d[k].a32 = 1'b1; d[k].len = 4'd2;
        end
        k7_edec u_edec (.in(d[k]), .mode, .mop(dec[k]));
    end
    always_comb begin
        info = '0;
        info.atom = in_atom;
        for (int k = 0; k < 3; k++) begin
            info.eip[k] = p_eip[k]; info.len[k] = 4'd1;
            mop[k] = dec[k];
            if (p_raw[k]) begin
                mop[k] = '0;
                mop[k].v = p_v[k]; mop[k].fp = 1'b1; mop[k].op = I_NONE;
                mop[k].fop = r_fop[k]; mop[k].pipe = r_pipe[k]; mop[k].msz = r_msz[k]; mop[k].ld = r_ld[k]; mop[k].mb = r_ld[k]; mop[k].st = r_st[k];
                mop[k].fdv = r_dv[k]; mop[k].fav = r_av[k]; mop[k].fbv = r_bv[k]; mop[k].fpush = r_push[k]; mop[k].fpop = r_pop[k];
                mop[k].fd = r_d[k]; mop[k].fa = r_a[k]; mop[k].fb = r_b[k];
            end
            if (p_br[k]) begin mop[k] = '0; mop[k].v = p_v[k]; mop[k].op = I_JCC; end
            if (!p_v[k]) mop[k].v = 1'b0;
            wx[k] = mop[k].v && p_br[k];
            wm[k] = mop[k].v && (mop[k].ld || mop[k].st);
            wf[k] = mop[k].v && mop[k].fp;
            is_fp[k] = wf[k]; is_ld[k] = mop[k].v && mop[k].ld; is_st[k] = mop[k].v && mop[k].st;
        end
        ready = icu_ready && fpu_ready;
        disp  = in_v && ready;
        wrong = '{v: wrong_v, all: 1'b0, tag: wrong_tag, head: '0};
        kill  = wrong;
        kill.head = head;
        if (trap) begin kill.v = 1'b1; kill.all = 1'b1; end
        for (int n = 0; n < 2; n++) ldr[n] = '{v: ld_v[n], own: 1'b1, tag: ld_tag[n], default: '0};
        res = '0;
        res[0].v = br_v; res[0].own = 1'b1; res[0].tag = br_tag;
        for (int n = 0; n < 2; n++) begin res[6 + n] = ld_q[n]; res[6 + n].v = ld_q[n].v && !miss[n]; end
    end
    always_ff @(posedge clk) begin
        for (int n = 0; n < 2; n++) begin ld_q[n] <= ldr[n]; ld_q[n].v <= ldr[n].v && !killed(ldr[n].tag, kill); end
        if (!rst_n) for (int n = 0; n < 2; n++) ld_q[n].v <= 1'b0;
    end
    k7_icu u_icu (.clk, .rst_n, .ready(icu_ready), .line, .disp, .mop, .wx, .wm, .wf, .wr('0), .wd('0), .fw('0), .info, .res, .ld_exc({X_NONE, X_NONE}),
                  .st_v({1'b0, st_v}), .st_tag({7'd0, st_tag}), .st_exc({X_NONE, X_NONE}), .st_sync('0), .re_v(1'b0), .re_tag('0), .fdone(done), .flt('0),
                  .br_tag('0), .br_pred(), .kill(wrong), .kill_eip('0), .head, .kill_cl(), .safe(), .old_v(), .old(), .ret_v(), .ret, .ret_dv(), .ret_st,
                  .ret_d(), .ret_val(), .ret_fw(), .ret_f(), .ret_eip(), .ret_end(), .ret_n(), .ret_start(), .ret_mark(), .ret_sr(), .ret_sr_i(), .ret_sr_d(),
                  .ret_cl(), .restore, .ev_v(1'b0), .ev(X_NONE), .ev_eip('0), .trap, .trap_exc(exc), .trap_eip, .trap_soft(), .trap_load(), .sent_back(),
                  .empty(), .settled(empty), .full(), .ret_br(), .ret_wrong(), .ret_taken());
    k7_fpu u_fpu (.clk, .rst_n, .ready(fpu_ready), .disp, .line, .mop, .ldr, .ldq(ld_d), .ld_miss(miss), .lsf, .done, .kill, .restore, .ret,
                  .ret_line(head), .cw(cw_), .sw, .es());
    assign trap_exc = 5'(exc);
    assign cw = {3'd0, cw_.x, cw_.rc, cw_.pc, 2'b01, cw_.m};
    assign {sd_v, sd_tag, sd} = {lsf.v, lsf.tag, lsf.data};
    assign late = u_fpu.late;
    assign emp  = u_fpu.top.emp;
    assign full  = u_fpu.u_sched.count == 4'd12;
    assign clash = 2'(u_fpu.add4.v) + 2'(u_fpu.add2.v) + 2'(u_fpu.move[0].v) > 2'd1 || 2'(u_fpu.mul.v) + 2'(u_fpu.rem.v) + 2'(u_fpu.move[1].v) > 2'd1 ||
                   2'(u_fpu.st4.v) + 2'(u_fpu.st2.v) + 2'(u_fpu.move[2].v) > 2'd1;
    for (genvar k = 0; k < 3; k++) assign {done_v[k], done_tag[k]} = {done[k].v, done[k].tag};
    always_comb begin
        rough = 1'b0;
        for (int i = 0; i < 8; i++) begin
            automatic freg_t f = u_fpu.map[i].ind ? FINDEF : u_fpu.u_regs.r[u_fpu.map[i].p];
            automatic logic [67:0] m = f.m;
            automatic logic [14:0] e = 15'(f.e - 18'd114688);
            if (f.k == K_ZERO) begin e = '0; m = '0; end
            if (f.k inside {K_INF, K_NAN, K_RAW}) e = '1;
            if (f.k == K_BAD) e = f.e[14:0];
            if (f.k == K_DEN) e = '0;
            if (f.k == K_NUM && f.e < FEMIN) begin m = f.m >> (FEMIN - f.e); e = '0; if ((m << (FEMIN - f.e)) != f.m) rough = 1'b1; end
            if (m[3:0] != '0) rough = 1'b1;
            r[i] = {f.k == K_RAW ? 1'b1 : f.s, e, m[67:4]};
        end
    end
endmodule
