// Floating-point unit: three pipes behind a stack map, a scheduler of 36 places and 88 registers (specification 13).
//
// MacroOps come from the same dispatch as those of the integer core. What they do is seen when the ICU retires them.
module k7_fpu
    import k7_pkg::*;
(
    input  logic             clk, rst_n,
    output logic             ready,             // for one more line
    input  logic             disp,
    input  logic [4:0]       line,
    input  mop_t [2:0]       mop,
    // Loads: data come in the clock of `ldr`. ld_miss, one clock later: they were wrong
    input  res_t [1:0]       ldr,
    input  logic [1:0][63:0] ldq,
    input  logic [1:0]       ld_miss,
    output lsf_t             lsf,               // data to store
    output fdone_t [2:0]     done,              // to the ICU
    input  kill_t            kill,
    input  logic             restore,
    input  logic [2:0]       ret,
    input  logic [4:0]       ret_line,
    // What has retired
    output fcw_t             cw,
    output logic [15:0]      sw,
    output logic             es
);
    fst_top_t      top;
    fname_t [15:0] map;
    preg_t [LINES-1:0][2:0] own;
    fcw_t          cw_new;
    logic          note_v, in_v, room, fix_v, fix64, late;
    logic [4:0]    note_line;
    fstk_t [2:0]   note;
    logic [1:0]    on_way;
    fop_t [2:0]    in;
    fout_t [2:0]   res;
    preg_t         fix_d;
    k7_fmap u_map (.clk, .rst_n, .disp, .line, .mop, .kill, .restore, .arch(top), .arch_map(map), .own, .note_v, .note_line, .note,
                   .busy(on_way), .out_v(in_v), .out(in));
    k7_fstat u_stat (.clk, .rst_n, .note_v, .note_line, .note, .res, .ret, .ret_line, .cw_new, .top, .map, .own, .cw, .sw, .es,
                     .fix_v, .fix64, .fix_d, .busy(late));
    assign ready = room && !late;

    // ---- SCHED ----
    fpick_t [2:0] pick, f;
    logic [2:0]   back, back_den;
    logic         m_take, m_end, m_dv, m_busy, r_take, r_dv, r_busy;
    tag_t         m_tag, r_tag;
    preg_t        m_d, r_d;
    k7_fsched u_sched (.clk, .rst_n, .kill, .busy(on_way), .room, .in_v, .in, .ldr, .ld_miss, .take(m_take || r_take), .take_end(m_end || r_take),
                       .take_tag(r_take ? r_tag : m_tag), .take_dv(r_take ? r_dv : m_dv), .take_d(r_take ? r_d : m_d), .div_busy(m_busy || r_busy),
                       .pick, .back, .back_den);

    // ---- FREG ----
    res_t [1:0]        ld_q;
    logic [1:0][63:0]  ld_d;
    preg_t [2:0][1:0]  ra;
    freg_t [2:0][1:0]  rd;
    logic [4:0]        we;
    preg_t [4:0]       wa;
    freg_t [4:0]       wd;
    fx_t [2:0]         fx, x;
    logic [2:0]        fx_v, x_v;
    k7_fregs u_regs (.clk, .rst_n, .ra, .rd, .we, .wa, .wd);
    always_comb for (int p = 0; p < 3; p++) begin
        ra[p][0] = f[p].o.ma ? f[p].o.d : f[p].o.a.p;
        ra[p][1] = f[p].o.mb ? f[p].o.d : f[p].o.b.p;
    end
    always_comb begin
        for (int p = 0; p < 3; p++) begin
            fop_t   o;
            freg_t  a, b, l;
            fconv_t c;
            logic   miss, den;
            o = f[p].o;
            a = o.a.ind && !o.ma ? FINDEF : rd[p][0];
            b = o.b.ind && !o.mb ? FINDEF : rd[p][1];
            l = f[p].now ? '{k: K_RAW, s: 1'b0, e: '0, m: {ld_d[f[p].port_], 4'd0}} : o.ma ? a : b;
            c = fconv(l.m[67:4], o.msz == 3'd3);
            den = 1'b0;
            if ((o.ma || o.mb) && l.k == K_RAW && ffloat(o.fop)) begin l = c.r; den = c.den; end
            if (o.ma) a = l;
            if (o.mb) b = l;
            miss = f[p].now && ld_miss[f[p].port_];
            back[p]     = f[p].v && !f[p].own && (miss || den);
            back_den[p] = !miss;
            fx_v[p] = f[p].v && !back[p] && !killed(o.tag, kill);
            fx[p] = '{tag: o.tag, own: f[p].own, fop: o.fop, st: o.st, pop: o.pop, msz: o.msz, k: o.k, au: o.av || o.ma, bu: o.bv || o.mb,
                      su: o.su, so: o.so, dv: o.dv, d: o.d, a: a, b: b};
        end
        for (int p = 0; p < 3; p++) begin we[p] = res[p].v && res[p].dv; wa[p] = res[p].d; wd[p] = res[p].r; end
        // Loaded data wait in the register of the place
        for (int n = 0; n < 2; n++) begin
            we[3 + n] = ld_q[n].v && !ld_miss[n] && !killed(ld_q[n].tag, kill);
            wa[3 + n] = own[ld_q[n].tag.line][ld_q[n].tag.place];
            wd[3 + n] = '{k: K_RAW, s: 1'b0, e: '0, m: {ld_d[n], 4'd0}};
        end
    end
    fpick_t fix;
    always_comb begin
        fix = '0;
        fix.v = 1'b1; fix.own = 1'b1; fix.o.fop = F_FIX; fix.o.mb = 1'b1; fix.o.dv = 1'b1; fix.o.d = fix_d;
    end
    always_ff @(posedge clk) begin
        ld_q <= ldr; ld_d <= ldq;
        f    <= pick;
        if (fix_v) f[2] <= fix;
        x <= fx; x_v <= fx_v;
        if (x_v[2] && x[2].fop == F_LDCW) cw_new <= '{x: x[2].b.m[16], rc: x[2].b.m[15:14], pc: x[2].b.m[13:12], m: x[2].b.m[9:4]};
        if (!rst_n) begin x_v <= '0; for (int p = 0; p < 3; p++) f[p].v <= 1'b0; for (int n = 0; n < 2; n++) ld_q[n].v <= 1'b0; end
    end

    // ---- FEXE ----
    fout_t [2:0] move;
    fout_t       add2, add4, mul, rem, st2, st4;
    for (genvar p = 0; p < 3; p++) begin : pipe
        k7_fmove u_move (.clk, .rst_n, .v(x_v[p]), .x(x[p]), .mask(cw.m), .kill, .out(move[p]));
        assign done[p] = '{v: res[p].v && !res[p].own, tag: res[p].tag, stop: res[p].s.stop, nost: res[p].s.nost};
    end
    k7_fadd u_add (.clk, .rst_n, .v(x_v[0]), .x(x[0]), .cw, .kill, .out2(add2), .out4(add4));
    k7_fmul u_mul (.clk, .rst_n, .v(x_v[1]), .x(x[1]), .cw, .kill, .take(m_take), .take_end(m_end), .take_tag(m_tag), .take_dv(m_dv), .take_d(m_d),
                   .busy(m_busy), .out(mul));
    k7_fprem u_rem (.clk, .rst_n, .v(x_v[1]), .x(x[1]), .cw, .kill, .take(r_take), .take_tag(r_tag), .take_dv(r_dv), .take_d(r_d), .busy(r_busy), .out(rem));
    k7_fstore u_store (.clk, .rst_n, .v(x_v[2]), .x(x[2]), .fixp(fix64 ? 2'd2 : fprec(cw.pc)), .cw, .sw, .kill, .out2(st2), .out4(st4), .lsf);
    always_comb begin
        res[0] = add4.v ? add4 : add2.v ? add2 : move[0];
        res[1] = mul.v ? mul : rem.v ? rem : move[1];
        res[2] = st4.v ? st4 : st2.v ? st2 : move[2];
    end
endmodule
