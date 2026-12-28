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
    output logic [2:0]        trap_exc,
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
    input  logic [1:0][2:0]   ld_exc, st_exc,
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
    mop_t [2:0] dec, line;
    info_t      info;
    logic       v, ready;
    mode_t      mode;
    assign mode = '{d32: d32, ss32: d32, default: '0};
    assign in = '{exc: X_NONE, eip: in_eip, first: in_first, last: in_last, taken: in_taken, target: in_target,
                  b: in_b, s: in_s, e: in_e, f: in_f};
    k7_predecode u_pre (.clk(pclk), .rst_n, .en(p_en), .start(p_start), .pos(p_pos), .d32, .b(p_b), .s(p_s), .e(p_e), .f(p_f),
                        .kind());
    k7_decode u_dec (.clk, .rst_n, .flush, .mode, .in_v, .in, .in_ready, .out_v(v), .out(dec), .info, .out_ready(ready));

    // Multiplications stand for the microcode of step 7; everything else of the vector path is an invalid opcode
    always_comb begin
        logic [2:0] x, rm;
        logic       one, mem;
        line = dec;
        x = info.modrm[5:3]; rm = info.modrm[2:0];
        mem = info.modrm[7:6] != 2'b11;
        one = info.opc[7:1] == 7'h7b;
        if (info.vec) begin
            line[1] = '0; line[2] = '0;
            line[0].nop = 1'b0; line[0].bi = 1'b0; line[0].dv = 1'b0; line[0].fw = '0; line[0].fr = '0;
            if ((info.opc == 8'haf || info.opc inside {8'h69, 8'h6b} || (one && x[2:1] == 2'b10)) &&
                    (!mem || dec[0].sz == 2'd2)) begin
                line[0].op = one && !x[0] ? I_MUL : I_IMUL;
                line[0].av = 1'b1; line[0].a = one ? R_AX : 5'(x); line[0].ah = 1'b0;
                line[0].bv = !mem; line[0].mb = mem; line[0].ld = mem;
                line[1].v = 1'b1; line[1].op = I_MULR; line[1].sz = dec[0].sz; line[1].fw = '1;
                if (one) begin
                    line[0].dv = 1'b1; line[0].d = R_AX;
                    line[1].dv = dec[0].sz != 2'd0; line[1].d = R_DX; line[1].cc = 4'd1;
                    if (dec[0].sz == 2'd1) begin line[0].basev = 1'b1; line[0].base = R_DX; end
                end else begin
                    line[1].dv = 1'b1; line[1].d = 5'(x); line[1].cc = 4'd0;
                    if (dec[0].sz == 2'd1) begin line[0].basev = 1'b1; line[0].base = 5'(x); end
                    if (info.opc != 8'haf) begin
                        line[0].bi = 1'b1; line[0].bv = 1'b0; line[0].mb = 1'b0; line[0].ma = mem;
                        line[0].a = 5'(rm); line[0].av = !mem;
                    end
                end
            end else line[0].exc = X_UD;
        end
    end

    lsd_t [2:0] lsd;
    lsa_t [2:0] lsa;
    lss_t [2:0] lss;
    res_t [1:0] ldr;
    exc_t       texc;
    kill_t      kill;
    logic [REGS-1:0][31:0] file;
    // Microcode gives all its places the address of the instruction. MULR is not an instruction of its own
    info_t path;
    logic [LINES-1:0] pair;
    always_comb begin
        path = info;
        if (info.vec) for (int k = 1; k < 3; k++) begin path.eip[k] = info.eip[0]; path.len[k] = info.len[0]; end
        instructions = 2'(ret[0]) + 2'(ret[1] && !pair[ret_line]) + 2'(ret[2]);
    end
    always_ff @(posedge clk) if (u_int.disp) pair[u_int.line] <= info.vec;
    k7_int u_int (.clk, .rst_n, .in_v(v), .in(line), .info(path), .in_ready(ready), .seg_base, .redirect, .redirect_eip, .trap,
                  .trap_exc(texc), .trap_eip, .ls_free, .lsd, .lsa, .lss, .ldr, .ld_miss,
                  .ld_exc({exc_t'(ld_exc[1]), exc_t'(ld_exc[0])}), .st_v, .st_tag, .st_exc({exc_t'(st_exc[1]), exc_t'(st_exc[0])}),
                  .kill, .ret_v, .ret, .ret_st, .ret_eip, .ret_line, .arch(file), .arch_f);
    assign redo = v && ready && info.redo;
    assign redo_eip = info.redo_eip;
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
        wait_ = v && !kill.v && u_int.icu_ready;
        seen = {u_int.pipe[0].u_agu.w.v && u_int.pipe[0].u_agu.go,
                u_int.kill.v && (ldr[0].v && killed(ldr[0].tag, kill) || ldr[1].v && killed(ldr[1].tag, kill)),
                u_int.pipe[0].u_q.gx != '0 && u_int.x[0].st && u_int.pipe[0].u_q.rs != '0,
                u_int.mul_lo_v && u_int.mul_hi_v,
                ret == 3'b111,
                u_int.restore && kill_q,
                ld_miss == 2'b11,
                u_int.taken[1][1] && u_int.pipe[1].u_q.tx != '0 && !u_int.x_v[1],
                u_int.u_mul.m2.v && killed(u_int.u_mul.m2.tag, kill),
                u_int.s_void != '0, u_int.a_void != '0, u_int.x_void != '0,
                trap && |{u_int.wrong[0] && u_int.res[0].v, u_int.wrong[1] && u_int.res[1].v, u_int.wrong[2] && u_int.res[2].v}, trap && ret != '0,
                2'(u_int.wrong[0] && u_int.x_vq[0]) + 2'(u_int.wrong[1] && u_int.x_vq[1]) + 2'(u_int.wrong[2] && u_int.x_vq[2]) > 2'd1,
                redirect && kill.tag.place == 2'd2, redirect && kill.tag.place == 2'd1, redirect && kill.tag.place == 2'd0,
                wait_ && (u_int.queue & ~u_int.room) == '0 && !ready,
                wait_ && !u_int.room[2], wait_ && !u_int.room[1], wait_ && !u_int.room[0],
                u_int.u_icu.count == 5'(LINES)};
        // Whole flag groups; a MacroOp has its result once; nothing older than the first line is in flight;
        // the rest of what the proofs assume
        bad = (kill.v && !kill.all && 5'(age(kill.tag, head) >> 2) >= u_int.u_icu.count) || (u_int.disp && u_int.restore) ||
              (ldr[0].v && ldr[1].v && ldr[0].tag == ldr[1].tag);
        for (int i = 0; i < 8; i++) begin
            for (int j = 0; j < i; j++)
                bad = bad || (u_int.res[i].v && u_int.res[j].v && u_int.res[i].tag == u_int.res[j].tag && u_int.res[i].own == u_int.res[j].own);
            for (int j = 0; j < 2; j++)
                bad = bad || (u_int.res[i].v && ldr[j].v && u_int.res[i].tag == ldr[j].tag && u_int.res[i].own == ldr[j].own);
        end
        for (int k = 0; k < 3; k++) if (u_int.disp && line[k].v)
            bad = bad || group_mask(groups(line[k].fw)) != line[k].fw;
        for (int i = 0; i < 8; i++) if (u_int.res[i].v && !killed(u_int.res[i].tag, kill))
            bad = bad || (i < 6 ? !u_int.u_icu.rob[u_int.res[i].tag.line][u_int.res[i].tag.place].wx
                               : !u_int.u_icu.rob[u_int.res[i].tag.line][u_int.res[i].tag.place].wm) ||
                         5'(age(u_int.res[i].tag, head) >> 2) >= u_int.u_icu.count;
    end

    // D: dispatch with EIP; I, G: issue to IEU or AGU; A: address; T: data to store; L: loaded value; X: result
    always_ff @(posedge clk) if (tell && rst_n) begin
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
        for (int i = 0; i < 2; i++) if (ld_v[i]) $write("L %0d %0d\n", clock, ld_tag[i]);
    end
endmodule
