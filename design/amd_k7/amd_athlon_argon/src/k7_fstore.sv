// FSTORE: numbers to memory, integers, constants, and the conversions that microcode and the unit itself need (specification 13.5, 13.7).
//
// FEXE1 moves the significand to the right, FEXE2 rounds it there, FEXE3 and FEXE4 move the leading bit to its place. FST leaves after
// FEXE2, all others after FEXE4.
module k7_fstore
    import k7_pkg::*;
(
    input  logic        clk, rst_n,
    input  logic        v,                      // in FEXE1
    input  fx_t         x,
    input  logic [1:0]  fixp,                   // F_FIX: precision of the operation that made the number
    input  fcw_t        cw,
    input  logic [15:0] sw,
    input  kill_t       kill,
    output fout_t       out2, out4,             // in FEXE2 and FEXE4
    output lsf_t        lsf
);
    // The constants with 68 bits, and whether something comes behind them (FLD1, FLDL2T, FLDL2E, FLDPI, FLDLG2, FLDLN2, FLDZ)
    typedef struct packed {logic [17:0] e; logic [67:0] m; logic t;} const_t;
    function automatic const_t constant(logic [2:0] k);
        unique case (k)
            3'd0:    return '{FBIAS, 68'h8_0000_0000_0000_0000, 1'b0};
            3'd1:    return '{FBIAS + 18'd1, 68'hd_49a7_84bc_d1b8_afe4, 1'b1};
            3'd2:    return '{FBIAS, 68'hb_8aa3_b295_c17f_0bbb, 1'b1};
            3'd3:    return '{FBIAS + 18'd1, 68'hc_90fd_aa22_168c_234c, 1'b1};
            3'd4:    return '{FBIAS - 18'd2, 68'h9_a209_a84f_bcff_7988, 1'b1};
            3'd5:    return '{FBIAS - 18'd1, 68'hb_1721_7f7d_1cf7_9abc, 1'b1};
            default: return '0;
        endcase
    endfunction
    typedef enum logic [2:0] {T_REG, T_FLT, T_INT, T_BITS} dst_t;           // register; single, double; integer; bits as they are
    typedef struct packed {
        logic        v;
        tag_t        tag;
        logic        own, dv, late;             // late: a store that leaves after FEXE4
        preg_t       d;
        dst_t        t;
        logic        st;
        logic [2:0]  msz;
        logic [1:0]  p;
        logic        hit;                       // the result is known: r, or `bits`
        freg_t       r;
        logic [63:0] bits;
        fst_t        s;
        logic        den;                       // the number becomes a K_DEN
        logic        de, sg;
        logic        norm;                      // it has to be normalized
        logic        place;                     // rounded where it is, not normalized
        logic        range;                     // like a result: it may be too great or too small
        logic        grid;                      // RND: 64 bits before the point
        logic        quiet_;                    // no flags
        logic [17:0] e;
        logic [67:0] m;
        logic        g, k;                      // k: something below g
        logic        up1;                       // without the shift, rounding would give the next power of two
    } s_t;
    s_t          a1, q1, a2, q2, a3, q3;
    fnum_t       a, b;
    logic [7:0]  n;                             // places to the right
    logic [69:0] out_, all;
    logic [17:0] emin_t;
    always_comb begin
        logic        nan, big;
        logic [63:0] i;
        logic [17:0] sc, d;
        const_t      c;
        fcut_t       k;
        fconv_t      raw;
        a  = fnum(x.a);
        b  = fnum(x.b);
        c  = constant(x.k);
        a1 = '0;
        a1.v = v && !killed(x.tag, kill);
        a1.tag = x.tag; a1.own = x.own; a1.dv = x.dv; a1.d = x.d; a1.st = x.st; a1.msz = x.msz;
        a1.late = fclocks(x.fop, x.pop) == 3'd4;
        a1.p  = 2'd2;
        a1.sg = b.s; a1.e = b.e; a1.m = b.m;
        n    = '0;
        emin_t = x.msz == 3'd3 ? 18'd130049 : 18'd130945;
        nan  = b.nan; big = 1'b0;
        i    = '0; sc = '0; d = '0; raw = '0;
        case (x.fop)
            F_ST: begin
                a1.t = T_FLT;
                a1.p = x.msz == 3'd3 ? 2'd1 : 2'd0;
                a1.range = 1'b1;
                d = emin_t - b.e;
                if (b.e < emin_t) n = d > 18'd127 ? 8'd127 : d[7:0];
                a1.s = fst_pre(x.su, 1'b0, 1'b0, 1'b0, x.su || b.bad || b.snan, cw.m);
                a1.hit = x.su || b.bad || b.nan || b.inf || b.zero;
                a1.r = x.su || b.bad ? FINDEF : b.nan ? fquiet(b) : x.b;
                if (b.inf && !x.su) a1.r = finf(b.s);
            end
            F_IST, F_RND: begin
                a1.t = x.fop == F_IST ? T_INT : T_REG;
                a1.place = 1'b1; a1.norm = 1'b1; a1.grid = x.fop == F_RND;
                big = b.e >= FBIAS + 18'd63 + 18'(x.fop == F_IST);
                d = FBIAS + 18'd63 - b.e;
                n = d > 18'd127 ? 8'd127 : d[7:0];
                if (x.fop == F_IST) begin
                    a1.hit = x.su || b.bad || b.nan || b.inf || b.zero || big;
                    a1.s = fst_pre(x.su, 1'b0, 1'b0, 1'b0, a1.hit && (x.su || !b.zero), cw.m);
                    a1.bits = b.zero && !x.su ? '0 : 64'd1 << (x.msz == 3'd1 ? 6'd15 : x.msz == 3'd2 ? 6'd31 : 6'd63);
                end else begin
                    a1.hit = x.su || b.bad || b.nan || b.inf || b.zero || big;
                    a1.de  = b.den;
                    if (!a1.hit) a1.e = FBIAS + 18'd63;
                    a1.s = fst_pre(x.su, 1'b0, 1'b0, b.den && !x.su, x.su || b.bad || b.snan, cw.m);
                    a1.r = x.su || b.bad ? FINDEF : b.nan ? fquiet(b) : b.inf ? finf(b.s) : x.b;
                end
            end
            F_ILD: begin
                unique case (x.msz)
                    3'd1:    i = 64'(signed'(x.b.m[19:4]));
                    3'd2:    i = 64'(signed'(x.b.m[35:4]));
                    default: i = x.b.m[67:4];
                endcase
                a1.sg = i[63]; a1.e = FBIAS + 18'd63; a1.m = {i[63] ? -i : i, 4'd0};
                a1.norm = 1'b1; a1.quiet_ = 1'b1;
                a1.hit = x.so || i == '0;
                a1.r = x.so ? FINDEF : fzero(1'b0);
                a1.s = fst_pre(x.so, x.so, 1'b0, 1'b0, x.so, cw.m);
            end
            F_CONST: begin
                a1.sg = 1'b0; {a1.e, a1.m} = {c.e, c.m};
                a1.quiet_ = 1'b1;
                a1.hit = x.so || x.k >= 3'd6;
                a1.r = x.so ? FINDEF : fzero(1'b0);
                a1.s = fst_pre(x.so, x.so, 1'b0, 1'b0, x.so, cw.m);
            end
            F_NORM: begin                       // a denormal number of memory
                a1.sg = x.msz == 3'd3 ? x.b.m[67] : x.b.m[35];
                a1.e  = emin_t;
                a1.m  = x.msz == 3'd3 ? {1'b0, x.b.m[55:4], 15'd0} : {1'b0, x.b.m[26:4], 44'd0};
                a1.norm = 1'b1; a1.quiet_ = 1'b1; a1.den = 1'b1;
            end
            F_FIX: begin
                a1.p = fixp;
                d = FEMIN - b.e;
                n = d > 18'd127 ? 8'd127 : d[7:0];
                a1.e = FEMIN;
                a1.place = 1'b1; a1.norm = 1'b1;
            end
            F_LD80: begin                       // significand A, sign and exponent B
                a1.sg = x.b.m[19];
                a1.e  = 18'(x.b.m[18:4]) + 18'd114688;
                a1.m  = {x.a.m[67:4], 4'd0};
                a1.quiet_ = 1'b1;
                if (x.b.m[18:4] == '0) begin
                    a1.e = FEMIN; a1.norm = !x.a.m[67]; a1.den = x.a.m[67];
                end
                a1.hit = 1'b1;
                if (x.so) a1.r = FINDEF;
                else if (x.b.m[18:4] == '0 && x.a.m[67:4] == '0) a1.r = fzero(a1.sg);
                else if (x.b.m[18:4] != '0 && !x.a.m[67]) a1.r = '{k: K_BAD, s: a1.sg, e: 18'(x.b.m[18:4]), m: a1.m};
                else if (x.b.m[18:4] == '1) a1.r = x.a.m[66:4] == '0 ? finf(a1.sg) : '{k: K_NAN, s: a1.sg, e: '1, m: a1.m};
                else a1.hit = 1'b0;
                a1.s = fst_pre(x.so, x.so, 1'b0, 1'b0, x.so, cw.m);
            end
            F_ST80L, F_ST80H: begin
                a1.t = T_BITS;
                // ST80H has the flags
                a1.s = fst_pre(x.su, 1'b0, 1'b0, 1'b0, x.su, cw.m);
                if (x.fop == F_ST80L) begin a1.s.f = '0; a1.s.c1_we = 1'b0; end
                d = FEMIN - b.e;
                if (b.e < FEMIN && !b.zero && !b.bad) n = d > 18'd127 ? 8'd127 : d[7:0];
                a1.bits = x.fop == F_ST80L ? {64{1'b0}} :
                    {48'd0, b.s, b.zero || b.e < FEMIN || b.den ? 15'd0 : b.bad && x.b.k != K_RAW ? b.e[14:0] : b.inf || b.nan || b.bad ? 15'h7fff : 15'(b.e - 18'd114688)};
                if (x.b.k == K_BAD) a1.bits[14:0] = b.e[14:0];
                if (x.su) a1.bits = 64'hffff;
                if (x.su) a1.m = FINDEF.m;
                if (x.su || b.zero || b.bad || b.inf || b.nan) n = '0;
                if (x.fop == F_ST80H) a1.hit = 1'b1;
                a1.quiet_ = 1'b1;
            end
            F_SCALE: begin                      // A times 2 to the integer part of B
                a1.sg = a.s; a1.m = a.m;
                sc = b.e < FBIAS ? 18'd0 : b.e >= FBIAS + 18'd16 ? 18'd65535 : 18'(b.m[67:52] >> (4'd15 - 4'(b.e - FBIAS)));
                a1.e = b.s ? a.e - sc : a.e + sc;
                a1.range = 1'b1;
                a1.de  = a.den || b.den;
                big = x.su || a.bad || b.bad || (!a.nan && !b.nan && b.inf && (b.s ? a.inf : a.zero));
                nan = a.nan || b.nan;
                a1.hit = big || nan || a.zero || a.inf || b.zero || b.inf || (b.e < FBIAS && !a.den);
                a1.r = big ? FINDEF : nan ? nan_of(a, b, 1'b1, 1'b1) : b.inf ? (b.s ? fzero(a.s) : finf(a.s)) : x.a;
                if (!big && !nan && a1.r.k == K_DEN) a1.r.k = K_NUM;
                a1.s = fst_pre(x.su, 1'b0, 1'b0, a1.de && !big && !nan, big || (!x.su && (a.snan || b.snan)), cw.m);
            end
            F_STCW: begin a1.t = T_BITS; a1.hit = 1'b1; a1.bits = {48'd0, 3'd0, cw.x, cw.rc, cw.pc, 2'b01, cw.m}; end
            F_STSW: begin a1.t = T_BITS; a1.hit = 1'b1; a1.bits = {48'd0, sw}; end
            default: a1.v = 1'b0;
        endcase
        k = fcut(a1.sg, a1.m, 1'b0, 1'b0, a1.p, cw.rc);
        a1.up1 = k.c;
        all  = {a1.m, 2'd0};
        out_ = all >> n[6:0];
        {a1.m, a1.g, a1.k} = {out_[69:1], out_[0]};
        if ((all & ~({70{1'b1}} << n[6:0])) != '0) a1.k = 1'b1;
        if (x.fop == F_CONST && c.t) a1.k = 1'b1;
    end

    // ---- FEXE2 ----
    logic [63:0] word;                          // what FST writes
    always_comb begin
        fcut_t       c;
        fres_t       r;
        logic        tiny, over, bar;
        logic [17:0] e, emax_t;
        logic [68:0] w;
        logic [63:0] i;
        a2 = q1;
        c = fcut(q1.sg, q1.m, q1.g, q1.k, q1.p, cw.rc);
        r = frange('{s: q1.sg, e: q1.e, m: q1.m, g: q1.g, t: q1.k}, c, q1.p, cw.rc, cw.m[3], cw.m[4], 1'b0);
        e = q1.e; tiny = 1'b0; over = 1'b0; bar = 1'b0; emax_t = '0; word = '0; i = '0; w = '0;
        if (q1.place) begin
            // The sum may have one bit more: it goes to the front again
            a2.m = c.m; a2.g = 1'b0; a2.k = 1'b0;
            w = {1'b0, q1.m} ;
            if (c.c) a2.e = q1.e + 18'd1;
            if (!q1.hit && !q1.s.drop) begin
                a2.s = '0;
                a2.s.f = {1'b0, c.pe, c.pe && !q1.grid && q1.t == T_REG, 2'd0, 1'b0, 1'b0};
                a2.s.f[1] = q1.de;
                a2.s.c1_we = 1'b1; a2.s.c1 = c.up;
                a2.s.stop = (a2.s.f[5:0] & ~cw.m) != '0;
            end
        end else if (q1.range && q1.t == T_REG && !q1.hit && !q1.s.drop) begin
            a2.r = r.r; a2.s = fst_of(r, cw.m, q1.de); a2.s.fix64 = 1'b1; a2.hit = 1'b1;
        end else if (!q1.hit && q1.t == T_REG) begin
            a2.m = c.m; if (c.c) a2.e = q1.e + 18'd1;
        end
        // ---- Integers: 64 bits before the point ----
        if (q1.t == T_INT && !q1.hit) begin
            i = c.m[67:4];
            // Too great for the size: more than 2^(n-1) - 1, or 2^(n-1) if it is negative
            over = c.c || (q1.msz == 3'd1 ? i > 64'h7fff + 64'(q1.sg) : q1.msz == 3'd2 ? i > 64'h7fff_ffff + 64'(q1.sg) : i > 64'h7fff_ffff_ffff_ffff + 64'(q1.sg));
            a2.bits = q1.sg ? -i : i;
            if (over) begin
                a2.bits = 64'd1 << (q1.msz == 3'd1 ? 6'd15 : q1.msz == 3'd2 ? 6'd31 : 6'd63);
                a2.s = fst_pre(1'b0, 1'b0, 1'b0, 1'b0, 1'b1, cw.m);
            end
        end
        if (q1.t == T_BITS && !q1.hit) a2.bits = q1.m[67:4];
        // ---- Single and double ----
        if (q1.t == T_FLT) begin
            emax_t = q1.msz == 3'd3 ? 18'd132094 : 18'd131198;
            if (!q1.hit) begin
                e = q1.e + 18'(c.c);
                // After the rounding. The shifted number is rounded in another place, so this was asked before the shift
                tiny = q1.e + 18'(q1.up1) < (q1.msz == 3'd3 ? 18'd130049 : 18'd130945);
                over = !tiny && e > emax_t;
                bar  = (over && !cw.m[3]) || (tiny && !cw.m[4]);
                a2.s.f = {1'b0, (c.pe || over) && !bar, tiny && (c.pe || !cw.m[4]), over, 3'd0};
                a2.s.c1 = c.up && !bar;
                if (over) begin
                    a2.hit = 1'b1;
                    a2.r = cw.rc == 2'd0 || (cw.rc == 2'd1 && q1.sg) || (cw.rc == 2'd2 && !q1.sg) ? finf(q1.sg) :
                           '{k: K_NUM, s: q1.sg, e: emax_t, m: ~({68{1'b1}} >> fbits(q1.p))};
                    a2.s.c1 = a2.r.k == K_INF && !bar;
                end
                a2.s.stop = (a2.s.f[5:0] & ~cw.m) != '0;
                a2.s.drop = bar;
            end
            // Bits of the format. Without a leading one the exponent is 0
            if (a2.hit) begin
                e = a2.r.e; w = {a2.r.m, 1'b0};
            end else w = {c.m, 1'b0};
            if (q1.msz == 3'd3) begin
                word = {a2.hit ? a2.r.s : q1.sg, 11'(e - 18'd130048), w[67:16]};
                if (a2.hit && a2.r.k == K_ZERO) word[62:0] = '0;
                else if (a2.hit && a2.r.k != K_NUM) word[62:52] = '1;
                else if (!a2.hit && q1.e < 18'd130049) word[62:52] = {10'd0, w[68]};
            end else begin
                word = {32'd0, a2.hit ? a2.r.s : q1.sg, 8'(e - 18'd130944), w[67:45]};
                if (a2.hit && a2.r.k == K_ZERO) word[30:0] = '0;
                else if (a2.hit && a2.r.k != K_NUM) word[30:23] = '1;
                else if (!a2.hit && q1.e < 18'd130945) word[30:23] = {7'd0, w[68]};
            end
            a2.bits = word;
        end
        if (q1.st && a2.s.drop) a2.s.nost = 1'b1;
    end
    // ---- FEXE3, FEXE4 ----
    logic [6:0] z3, z4;
    freg_t      r4;
    always_comb begin
        a3 = q2;
        z3 = fzeros({q2.m, 1'b0});
        a3.m = q2.m << z3;
        r4 = '{k: q3.den ? K_DEN : K_NUM, s: q3.sg, e: q3.norm ? q3.e - 18'(z4) : q3.e, m: q3.m};
        if (q3.m == '0) r4 = fzero(q3.sg);
        if (q3.hit || q3.s.drop) r4 = q3.r;
    end
    always_ff @(posedge clk) begin
        q1 <= a1; q2 <= a2; q3 <= a3; z4 <= z3;
        q2.v <= q1.v && q1.late && !killed(q1.tag, kill);
        q3.v <= q2.v && !killed(q2.tag, kill);
        if (!rst_n) begin q1.v <= 1'b0; q2.v <= 1'b0; q3.v <= 1'b0; end
    end
    assign out2 = '{v: q1.v && !q1.late && !killed(q1.tag, kill), own: q1.own, dv: 1'b0, tag: q1.tag, d: q1.d, r: '0, s: a2.s};
    assign out4 = '{v: q3.v && !killed(q3.tag, kill), own: q3.own, dv: q3.dv, tag: q3.tag, d: q3.d, r: r4, s: q3.s};
    assign lsf  = q3.v && q3.st ? '{v: !killed(q3.tag, kill), tag: q3.tag, data: q3.bits} :
                  '{v: out2.v && q1.st, tag: q1.tag, data: a2.bits};
endmodule
