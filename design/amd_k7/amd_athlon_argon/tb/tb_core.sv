// Bench of the integer core behind the real decoders. The C++ side is the fetch and the load/store unit.
// With `tell` it prints when each operation of each MacroOp is in which stage.
module tb_core
    import k7_pkg::*;
(
    input  logic              clk, pclk, rst_n, flush,      // flush: of the decoders
    input  logic              d32,
    // Predecoder, on its own clock
    input  logic              p_en, p_start,
    input  logic [2:0]        p_pos,
    input  logic [7:0][7:0]   p_b,
    output logic [7:0]        p_s, p_e, p_f,
    // Window
    input  logic              in_v,
    input  logic [31:0]       in_eip, in_target,
    input  logic [3:0]        in_first, in_last,
    input  logic              in_taken,
    input  logic [15:0][7:0]  in_b,
    input  logic [15:0]       in_s, in_e, in_f,
    output logic              in_ready,
    // Core
    input  logic              tell,
    input  logic [31:0]       clock,
    input  logic [7:0][31:0]  seg_base,
    output logic              redo, redirect, trap,
    output logic [31:0]       redo_eip, redirect_eip, trap_eip,
    output logic [4:0]        trap_exc,
    input  logic [3:0]        ls_free,
    output logic [2:0]        ls_v, ls_ld, ls_st, ls_own,
    output logic [2:0][6:0]   ls_tag,
    output logic [2:0][4:0]   ls_d,
    output logic [2:0][2:0]   ls_msz,
    output logic [2:0]        la_v, sd_v,
    output logic [2:0][6:0]   la_tag, sd_tag,
    output logic [2:0][31:0]  la_lin, sd_data,
    input  logic [1:0]        ld_v, ld_own, ld_miss, st_v,
    input  logic [1:0][6:0]   ld_tag, st_tag,
    input  logic [1:0][4:0]   ld_d,
    input  logic [1:0][31:0]  ld_data,
    input  logic [1:0][3:0]   ld_exc, st_exc,
    output logic              kill_v, kill_all,
    output logic [6:0]        kill_tag,
    output logic [4:0]        head,
    output logic              ret_v,
    output logic [2:0]        ret, ret_st,
    output logic [1:0]        instructions,         // that retire
    output logic [31:0]       ret_eip,
    output logic [4:0]        ret_line,
    output logic [7:0][31:0]  arch,
    output logic [5:0]        arch_f,
    output logic [22:0]       seen,                 // situations that the tests have to reach, SEEN in test_core.py
    output logic              bad                   // a rule of the specification is broken
);
    win_t       in;
    mop_t [2:0] line;
    info_t      info;
    logic       v, ready;
    sreg_t      init;
    // Without limits: those are for test_real.py
    always_comb begin
        init = sreg_reset();
        init.base = seg_base; init.limit = '1; init.cr0 = 32'h10;
        init.attr[1][14] = d32; init.attr[2][14] = d32;
    end
    assign in = '{exc: X_NONE, cl: '0, eip: in_eip, first: in_first, last: in_last, taken: in_taken, target: in_target,
                  b: in_b, s: in_s, e: in_e, f: in_f};
    k7_predecode u_pre (.clk(pclk), .rst_n, .en(p_en), .start(p_start), .pos(p_pos), .d32, .b(p_b), .s(p_s), .e(p_e), .f(p_f),
                        .kind());
    lsd_t [2:0] lsd;
    lsa_t [2:0] lsa;
    lss_t [2:0] lss;
    res_t [1:0] ldr;
    exc_t       texc;
    kill_t      kill;
    logic [REGS-1:0][31:0] file;
    logic        ret_end;
    logic [REGS-1:0][31:0] start_r;
    always_comb begin start_r = regs_reset(); start_r[R_DX] = '0; end
    k7_core u_core (.clk, .rst_n, .init, .init_r(start_r), .flush, .win_v(in_v), .win(in), .win_ready(in_ready), .redo, .redo_eip, .redo_cl(),
                    .redirect, .redirect_eip, .kill_cl(), .ret_cl(), .trap, .ret_end, .trap_exc(texc), .trap_eip, .exc_v(1'b0), .exc(X_NONE),
                    .exc_pf('0), .ls_free, .lsd, .lsa, .lss, .ldr, .ld_miss, .ld_exc({exc_t'(ld_exc[1]), exc_t'(ld_exc[0])}), .st_v,
                    .st_sync('0), .st_tag, .st_exc({exc_t'(st_exc[1]), exc_t'(st_exc[0])}), .re_v(1'b0), .re_tag('0), .kill, .safe(), .old_v(), .old(),
                    .ls_quiet(1'b1), .drain(), .mode(), .sreg(), .tlb_flush(), .tlb_flush_all(), .tlb_inv(), .tlb_lin(), .exact(), .pd_v(), .pd_a(), .pd('0), .pins('0), .go(1'b0), .go_eip('0), .a20(), .shutdown(), .stopped(), .halted(), .v, .ready, .line, .info,
                    .ret_v, .ret, .ret_st, .ret_n(instructions), .ret_eip, .ret_line, .arch(file), .arch_f,
                    .ty_we(), .ty_a(), .ty_d(), .ty_q('0), .ty_known(1'b0), .ty_bad(1'b0), .all_v(), .all_drop(), .all_done(1'b1), .err('0), .pm('0));
    assign trap_exc = texc;
    assign {kill_v, kill_all, kill_tag, head} = kill;
    always_comb begin
        for (int i = 0; i < 8; i++) arch[i] = file[i];
        for (int k = 0; k < 3; k++) begin
            {ls_v[k], ls_ld[k], ls_st[k], ls_own[k]} = {lsd[k].v, lsd[k].ld, lsd[k].st, lsd[k].own};
            ls_tag[k] = lsd[k].tag; ls_d[k] = lsd[k].d; ls_msz[k] = lsd[k].msz;
            {la_v[k], la_tag[k], la_lin[k]} = lsa[k];
            {sd_v[k], sd_tag[k], sd_data[k]} = lss[k];
        end
        for (int i = 0; i < 2; i++)
            ldr[i] = '{v: ld_v[i], own: ld_own[i], tag: ld_tag[i], dv: !ld_own[i], d: ld_d[i], data: ld_data[i], default: '0};
    end

    logic kill_q;
    always_ff @(posedge clk) kill_q <= kill.v;
    always_comb begin
        logic wait_;
        wait_ = v && !kill.v && u_core.u_int.icu_ready;
        seen = {u_core.u_int.pipe[0].u_agu.w.v && u_core.u_int.pipe[0].u_agu.go,
                u_core.u_int.kill.v && (ldr[0].v && killed(ldr[0].tag, kill) || ldr[1].v && killed(ldr[1].tag, kill)),
                u_core.u_int.pipe[0].u_q.gx != '0 && u_core.u_int.x[0].st && u_core.u_int.pipe[0].u_q.rs != '0,
                u_core.u_int.mul_lo_v && u_core.u_int.mul_hi_v,
                ret == 3'b111,
                u_core.u_int.restore && kill_q,
                ld_miss == 2'b11,
                u_core.u_int.taken[1][1] && u_core.u_int.pipe[1].u_q.tx != '0 && !u_core.u_int.x_v[1],
                u_core.u_int.u_mul.m2.v && killed(u_core.u_int.u_mul.m2.tag, kill),
                u_core.u_int.s_void != '0, u_core.u_int.a_void != '0, u_core.u_int.x_void != '0,
                trap && |{u_core.u_int.wrong[0] && u_core.u_int.res[0].v, u_core.u_int.wrong[1] && u_core.u_int.res[1].v, u_core.u_int.wrong[2] && u_core.u_int.res[2].v}, trap && ret != '0,
                2'(u_core.u_int.wrong[0] && u_core.u_int.x_vq[0]) + 2'(u_core.u_int.wrong[1] && u_core.u_int.x_vq[1]) + 2'(u_core.u_int.wrong[2] && u_core.u_int.x_vq[2]) > 2'd1,
                redirect && kill.tag.place == 2'd2, redirect && kill.tag.place == 2'd1, redirect && kill.tag.place == 2'd0,
                wait_ && (u_core.u_int.queue & ~u_core.u_int.room) == '0 && !ready,
                wait_ && !u_core.u_int.room[2], wait_ && !u_core.u_int.room[1], wait_ && !u_core.u_int.room[0],
                u_core.u_int.u_icu.count == 5'(LINES)};
        // Whole flag groups; a MacroOp has its result once; nothing older than the first line is in flight;
        // the rest of what the proofs assume
        bad = (kill.v && !kill.all && 5'(age(kill.tag, head) >> 2) >= u_core.u_int.u_icu.count) || (u_core.u_int.disp && u_core.u_int.restore) ||
              (ldr[0].v && ldr[1].v && ldr[0].tag == ldr[1].tag);
        // One result on each bus
        bad = bad || (u_core.u_int.div_done && (|u_core.u_int.ends[1:0] || u_core.u_int.mul_lo_v || u_core.u_int.mul_hi_v)) ||
              (u_core.u_int.ends[0] && u_core.u_int.mul_lo_v) || (u_core.u_int.ends[1] && u_core.u_int.mul_hi_v);
        for (int i = 0; i < 8; i++) begin
            for (int j = 0; j < i; j++)
                bad = bad || (u_core.u_int.res[i].v && u_core.u_int.res[j].v && u_core.u_int.res[i].tag == u_core.u_int.res[j].tag && u_core.u_int.res[i].own == u_core.u_int.res[j].own);
            for (int j = 0; j < 2; j++)
                bad = bad || (u_core.u_int.res[i].v && ldr[j].v && u_core.u_int.res[i].tag == ldr[j].tag && u_core.u_int.res[i].own == ldr[j].own);
        end
        for (int k = 0; k < 3; k++) if (u_core.u_int.disp && line[k].v)
            bad = bad || group_mask(groups(line[k].fw)) != line[k].fw;
        for (int i = 0; i < 8; i++) if (u_core.u_int.res[i].v && !killed(u_core.u_int.res[i].tag, kill))
            bad = bad || (i < 6 ? !u_core.u_int.u_icu.rob[u_core.u_int.res[i].tag.line][u_core.u_int.res[i].tag.place].wx
                               : !u_core.u_int.u_icu.rob[u_core.u_int.res[i].tag.line][u_core.u_int.res[i].tag.place].wm) ||
                         5'(age(u_core.u_int.res[i].tag, head) >> 2) >= u_core.u_int.u_icu.count;
    end

    // D: dispatch with EIP; I, G: issue to IEU or AGU; A: address; T: data to store; L: loaded value; X: result
    always_ff @(posedge clk) if (tell && rst_n) begin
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
        for (int i = 0; i < 2; i++) if (ld_v[i]) $write("L %0d %0d\n", clock, ld_tag[i]);
    end
endmodule
