// FADD: sum and difference in four clocks, comparisons in two (specification 13.5).
//
// Far path: the smaller number moves to the right, and the sum has its leading bit at most one place away. Close path, for a difference with
// exponents that differ by at most one: nothing is lost on the right, but the result may have to move far to the left.
module k7_fadd
    import k7_pkg::*;
(
    input  logic   clk, rst_n,
    input  logic   v,                           // in FEXE1
    input  fx_t    x,
    input  fcw_t   cw,
    input  kill_t  kill,
    output fout_t  out2, out4                   // in FEXE2 and FEXE4
);
    // ---- FEXE1: order, distance; what needs no sum ----
    typedef struct packed {
        logic        hit;                       // the result is known
        freg_t       r;
        fst_t        s;
        logic        de;
        logic        sub, close, sx, both0;
        logic [6:0]  n;                         // distance, 127 at most
        logic [17:0] e;
        logic [67:0] x, y;
    } one_t;
    one_t  a1, q1;
    logic  v1, v2, v3;
    fx_t   x1, x2, x3;
    fnum_t a, b;
    logic  cmp, gt, eq, lt, sb;
    fst_t  cs, cs_q;
    always_comb begin
        logic        big, ie, inv, nan;
        logic [17:0] d;
        a  = fnum(x.a);
        b  = fnum(x.b);
        sb = b.s ^ (x.fop == F_SUB);
        // Zero has the lowest exponent and significand
        big = {b.e, b.m} > {a.e, a.m};
        d   = big ? b.e - a.e : a.e - b.e;
        a1  = '0;
        a1.sub = a.s ^ sb;
        a1.sx  = big ? sb : a.s;
        a1.e   = big ? b.e : a.e;
        a1.x   = big ? b.m : a.m;
        a1.y   = big ? a.m : b.m;
        a1.n   = d > 18'd126 ? 7'd127 : d[6:0];
        a1.close = a1.sub && d <= 18'd1;
        a1.both0 = a.zero && b.zero && !a1.sub;
        nan = (x.au && a.nan) || (x.bu && b.nan);
        inv = x.su || (x.au && a.bad) || (x.bu && b.bad);
        ie  = inv;
        a1.hit = 1'b1;
        a1.r   = FINDEF;
        if (inv) ;
        else if (nan) begin a1.r = nan_of(a, b, x.au, x.bu); ie = a.snan || b.snan; end
        else if (a.inf || b.inf) begin
            ie = a.inf && b.inf && a1.sub;
            if (!ie) a1.r = finf(a.inf ? a.s : sb);
        end else a1.hit = 1'b0;
        a1.de = !ie && !nan && (a.den || b.den);
        a1.s  = fst_pre(x.su, 1'b0, 1'b0, a1.de, ie, cw.m);
        // ---- Comparison; with FTST, B is zero ----
        cmp = x.fop inside {F_COM, F_UCOM, F_TST};
        gt  = 1'b0; eq = 1'b0; lt = 1'b0;
        if (x.fop == F_TST) begin eq = a.zero; lt = !a.zero && a.s; end
        else if (a.inf || b.inf) begin
            eq = a.inf && b.inf && a.s == b.s;
            lt = !eq && (a.inf ? a.s : !b.s);
        end else begin
            eq = (a.zero && b.zero) || (!big && {b.e, b.m} == {a.e, a.m} && a.s == b.s);
            lt = !eq && (a.zero ? !b.s : b.zero ? a.s : a.s != b.s ? a.s : a.s != big);
        end
        // FCOM and FTST take every NaN for an invalid operation, FUCOM only a signaling one
        ie = inv || (nan && (x.fop != F_UCOM || (x.au && a.snan) || (x.bu && b.snan)));
        cs = fst_pre(x.su, 1'b0, 1'b0, !ie && !nan && ((x.au && a.den) || (x.bu && b.den)), ie, cw.m);
        cs.ccm = 3'b111;
        cs.cc  = inv || nan ? 3'b111 : {eq, 1'b0, lt};
        if (x.fop == F_XAM) begin
            cs = '0;
            cs.c1_we = 1'b1; cs.c1 = b.s;
            cs.ccm = 3'b111;
            cs.cc  = x.su ? 3'b101 : b.bad ? 3'b000 : b.nan ? 3'b001 : b.inf ? 3'b011 : b.zero ? 3'b100 : b.den ? 3'b110 : 3'b010;
        end
    end
    always_ff @(posedge clk) begin
        v1 <= v && (cmp || x.fop inside {F_XAM, F_ADD, F_SUB}) && !killed(x.tag, kill);
        v2 <= v1 && x1.fop inside {F_ADD, F_SUB} && !killed(x1.tag, kill);
        v3 <= v2 && !killed(x2.tag, kill);
        x1 <= x; x2 <= x1; x3 <= x2;
        q1 <= a1; cs_q <= cs;
        if (!rst_n) {v1, v2, v3} <= '0;
    end
    assign out2 = '{v: v1 && !(x1.fop inside {F_ADD, F_SUB}) && !killed(x1.tag, kill), own: 1'b0, dv: 1'b0, tag: x1.tag, d: x1.d, r: '0, s: cs_q};

    // ---- FEXE2: shift to the right, or the difference and its leading zeros ----
    typedef struct packed {one_t o; logic [71:0] y; logic [68:0] diff; logic [6:0] z;} two_t;
    two_t a2, q2;
    always_comb begin
        logic [71:0] y;
        a2.o = q1;
        y = {1'b0, q1.y, 3'd0};
        a2.y = y >> q1.n;
        a2.y[0] = a2.y[0] || (y & ~({72{1'b1}} << q1.n)) != '0;
        a2.diff = {q1.x, 1'b0} - (q1.n[0] ? {1'b0, q1.y} : {q1.y, 1'b0});
        a2.z = fzeros(a2.diff);
    end
    // ---- FEXE3: the sum, or the shift to the left ----
    typedef struct packed {one_t o; logic [71:0] sum; logic [68:0] near_; logic [6:0] z;} three_t;
    three_t a3, q3;
    always_comb begin
        a3.o = q2.o; a3.z = q2.z;
        a3.sum = {1'b0, q2.o.x, 3'd0} + (q2.y ^ {72{q2.o.sub}}) + 72'(q2.o.sub);
        a3.near_ = q2.diff << q2.z;
    end
    always_ff @(posedge clk) begin q2 <= a2; q3 <= a3; end

    // ---- FEXE4: select and round ----
    always_comb begin
        fraw_t u;
        fres_t r;
        logic  none;
        u = '{s: q3.o.sx, e: q3.o.e, m: q3.sum[70:3], g: q3.sum[2], t: q3.sum[1:0] != 2'd0};
        none = 1'b0;
        if (q3.o.close) begin
            none = q3.z == 7'd69;
            u.e = q3.o.e - 18'(q3.z); u.m = q3.near_[68:1]; u.g = q3.near_[0]; u.t = 1'b0;
        end else if (q3.sum[71]) begin u.e = q3.o.e + 18'd1; u.m = q3.sum[71:4]; u.g = q3.sum[3]; u.t = q3.sum[2:0] != 3'd0; end
        else if (!q3.sum[70]) begin u.e = q3.o.e - 18'd1; u.m = q3.sum[69:2]; u.g = q3.sum[1]; u.t = q3.sum[0]; end
        r = fround(u, fprec(cw.pc), cw.rc, cw.m[3], cw.m[4], fprec(cw.pc) == 2'd2);
        out4 = '{v: v3 && !killed(x3.tag, kill), own: 1'b0, dv: x3.dv, tag: x3.tag, d: x3.d, r: r.r, s: fst_of(r, cw.m, q3.o.de)};
        if (q3.o.both0) begin out4.r = fzero(q3.o.sx); out4.s = q3.o.s; end
        else if (none) begin out4.r = fzero(cw.rc == 2'd1); out4.s = q3.o.s; end
        if (q3.o.hit || q3.o.s.drop) begin out4.r = q3.o.r; out4.s = q3.o.s; end
    end
endmodule
