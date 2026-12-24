// Floating-point unit (TRM 18524C sec. 2.2.3, SDG 20007E table 2-3): detect
// (fmv), add and multiply pipes behind one reservation station and one
// result port. Operands and results use the 82-bit internal format
// {sign, 17-bit exponent (bias FFFFh), 64-bit significand}; a ROP pair
// carries the low 41 and the high 41 bits. Values that x87 memory holds with
// a denormal exponent are normalized; exponents below 8000h hold the raw
// 15-bit exponent of zeros, pseudo-denormals and unsupported encodings.
// Divide, square root, partial remainder and BCD run one step per clock.
module k5_fpu
    import k5_pkg::*;
(
    input  logic        clk, rst_n,
    input  rs_t         lo, hi,         // station head: FPFILL and the operation
    input  logic        flush,          // some ROPs are cancelled ...
    input  logic [15:0] kill,           // ... these
    input  logic [15:0] fcw,
    output logic        pop,
    output res_t        rl, rh          // registered results
);
    typedef struct packed {
        logic s; logic [16:0] e; logic [63:0] m;
        logic z, inf, nan, snan, uns, den;
    } fop_t;
    typedef struct packed {logic s; logic [16:0] e; logic [63:0] m;} fv_t;
    localparam fv_t INDEF = '{1'b1, 17'h1ffff, 64'hc000000000000000};
    localparam logic signed [19:0] EMINX = 20'h0c001, EMAXX = 20'h13ffe;

    function automatic logic [6:0] lzc(input logic [63:0] v);
        lzc = 64;
        for (int i = 0; i < 64; i++) if (v[i]) lzc = 7'(63 - i);
    endfunction
    function automatic fop_t cls(input fv_t v);
        cls = '{v.s, v.e, v.m, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 1'b0};
        if (v.e == 17'h1ffff) begin
            if (!v.m[63]) cls.uns = 1;
            else if (v.m[62:0] == 0) cls.inf = 1;
            else begin cls.nan = 1; cls.snan = !v.m[62]; end
        end else if (v.e[16:15] == 0) begin
            if (v.m == 0 && v.e[14:0] == 0) cls.z = 1;
            else if (v.m[63]) begin cls.den = 1; cls.e = 17'h0c001; end
            else cls.uns = 1;
        end else cls.den = v.e < 17'h0c001;
    endfunction
    // Memory formats to the internal format
    function automatic fv_t cvt(input logic [3:0] fmt, input logic [31:0] h, input logic [31:0] l, input logic [15:0] x);
        logic [6:0] k;
        logic [63:0] m;
        logic [15:0] e;
        cvt = '0;
        case (fmt)
            1: begin
                cvt.s = l[31]; m = {1'b0, l[22:0], 40'b0}; k = lzc(m);
                if (l[30:23] == 8'hff) begin cvt.e = 17'h1ffff; cvt.m = {1'b1, l[22:0], 40'b0}; end
                else if (l[30:23] != 0) begin cvt.e = 17'd65408 + 17'(l[30:23]); cvt.m = {1'b1, l[22:0], 40'b0}; end
                else if (l[22:0] != 0) begin cvt.e = 17'd65409 - 17'(k); cvt.m = m << k; end
            end
            2: begin
                cvt.s = h[31]; m = {1'b0, h[19:0], l, 11'b0}; k = lzc(m);
                if (h[30:20] == 11'h7ff) begin cvt.e = 17'h1ffff; cvt.m = {1'b1, h[19:0], l, 11'b0}; end
                else if (h[30:20] != 0) begin cvt.e = 17'd64512 + 17'(h[30:20]); cvt.m = {1'b1, h[19:0], l, 11'b0}; end
                else if (m != 0) begin cvt.e = 17'd64513 - 17'(k); cvt.m = m << k; end
            end
            4: begin
                e = {1'b0, x[14:0]}; m = {h, l}; k = lzc(m);
                cvt.s = x[15]; cvt.m = m;
                if (e == 16'h7fff) cvt.e = 17'h1ffff;
                else if (e != 0 && m[63]) cvt.e = 17'h0c000 + {1'b0, e};
                else if (e == 0 && !m[63] && m != 0) begin cvt.e = 17'h0c001 - 17'(k); cvt.m = m << k; end
                else cvt.e = {1'b0, e};
            end
            default: ;
        endcase
    endfunction
    function automatic fv_t quiet(input fop_t x);
        return '{x.s, 17'h1ffff, x.m | 64'h4000000000000000};
    endfunction

    // ------------------------------------------------------------------
    // Issue (E1). Results of the last clock can bypass the station.
    logic f1, isint, alo, ahi, blo, bhi, conv, rdy, um, busy;
    logic [40:0] al, ah, bl, bh;
    fpu_op_t op;
    logic [8:0] rsv;                    // result port reservations, by distance
    logic [3:0] lat;
    logic iter;
    fop_t a, b;
    fv_t av, bv;
    logic [3:0] mulbusy;
    assign f1 = lo.v && hi.v && !kill[lo.tag] && !kill[hi.tag];
    assign op = fpu_op_t'(hi.r.op);
    assign isint = op == F_IMUL || op == F_UMUL;
    always_comb begin
        alo = lo.ar; ahi = hi.ar; blo = lo.br; bhi = hi.br;
        al = lo.a; ah = hi.a; bl = lo.b; bh = hi.b;
        if (rl.v && rl.fp) begin
            if (!alo && lo.at == rl.tag) begin alo = 1; al = rl.d; end
            if (!blo && lo.bt == rl.tag) begin blo = 1; bl = rl.d; end
        end
        if (rh.v && rh.fp) begin
            if (!ahi && hi.at == rh.tag) begin ahi = 1; ah = rh.d; end
            if (!bhi && hi.bt == rh.tag) begin bhi = 1; bh = rh.d; end
        end
        // Operands from other units spend one clock in the format converter.
        conv = isint || !((lo.ar && !lo.ac) || (hi.ar && !hi.ac) || (lo.br && !lo.bc) || (hi.br && !hi.bc));
        rdy = f1 && alo && ahi && blo && bhi && conv && !busy;
        av = {ah, al};
        bv = op == F_FLG || hi.r.cc == 0 || hi.r.cc == 3 || hi.r.cc == 5 || hi.r.cc == 6 ? fv_t'({bh, bl}) : cvt(hi.r.cc, bh[31:0], bl[31:0], al[15:0]);
        a = cls(av); b = cls(bv);
        // Denormal memory operands are normal numbers after the conversion.
        if (op != F_FLG && hi.r.cc == 1 && bl[30:23] == 0 && bl[22:0] != 0) b.den = 1;
        if (op != F_FLG && hi.r.cc == 2 && bh[30:20] == 0 && !b.z) b.den = 1;
        um = hi.r.um && !hi.r.fpi;      // microcode arithmetic: full precision, no exceptions
        lat = 3; iter = 0;
        case (op)
            F_MOV, F_CHS, F_ABS, F_COM, F_UCOM, F_TST, F_XAM, F_STS, F_STD, F_STXM, F_STXE, F_LDC, F_BSTH, F_CLS: lat = 2;
            F_ILD: lat = 4;
            // ASSUMPTION A12: the multiplier is short when either operand has 32 zero low bits.
            F_MUL: lat = a.m[31:0] == 0 || b.m[31:0] == 0 ? 4'd4 : 4'd6;
            F_MULL: lat = 6;
            F_SCALE: lat = 6;
            F_RND: lat = 7;
            F_XEXP, F_XSIG: lat = 8;
            F_DIV, F_DIVR, F_SQRT, F_REM, F_REM1, F_BLD, F_BST: iter = 1;
            default: ;
        endcase
        pop = rdy && (iter ? rsv == 0 : !rsv[lat]) && !(op == F_MUL && mulbusy != 0);
    end

    // ------------------------------------------------------------------
    // E2: detect special cases, add, multiply
    typedef struct packed {
        logic v; logic [3:0] tl, th; logic dv; logic um; logic [1:0] rc, pc; logic [5:0] mk;
        fpu_op_t op; logic [3:0] cc; logic ea, eb, ed; logic [1:0] sz;
    } ctl_t;
    ctl_t c1;
    fop_t a1, b1;
    logic [31:0] ia, ib;
    logic [5:0] fin;
    always_ff @(posedge clk) begin
        rsv <= {1'b0, rsv[8:1]};
        mulbusy <= mulbusy == 0 ? 4'd0 : mulbusy - 4'd1;
        c1.v <= 0;
        if (pop) begin
            if (!iter) rsv <= {1'b0, rsv[8:1]} | (9'd1 << (lat - 4'd1));
            if (op == F_MUL && lat == 6) mulbusy <= 1;
            c1 <= '{1'b1, lo.tag, hi.tag, lo.r.dv || hi.r.dv, um, um || op == F_FLG ? 2'd0 : fcw[11:10], um ? 2'd3 : fcw[9:8], um ? 6'h3f : fcw[5:0],
                    op, hi.r.cc, hi.r.ea, hi.r.eb, hi.r.ed, hi.r.sz};
            a1 <= a; b1 <= b; ia <= isint && lo.r.ahi ? {24'b0, al[15:8]} : al[31:0]; ib <= isint && lo.r.bhi ? {24'b0, bl[15:8]} : bl[31:0]; fin <= hi.f;
            if (op == F_ILD || op == F_LDC) b1.m <= op == F_LDC || hi.r.cc != 6 ? {32'b0, bl[31:0]} : {bh[31:0], bl[31:0]};
            if (op == F_BLD) begin b1.m <= {bh[31:0], bl[31:0]}; a1.m[15:0] <= al[15:0]; end
        end
        if (flush && c1.v && kill[c1.tl]) c1.v <= 0;
        if (!rst_n) begin rsv <= 0; c1.v <= 0; mulbusy <= 0; end
    end

    typedef struct packed {
        logic s; logic signed [19:0] e; logic [63:0] m; logic g, st;
        logic sp; fv_t sv;              // special result
        logic [5:0] ex; logic sf, c1; logic ccv; logic [2:0] cc;
        logic full;                     // 64-bit precision whatever PC says
        logic raw; logic [31:0] rlo, rhi; logic [5:0] f;   // integer results
    } s2_t;
    s2_t x2, d2;
    ctl_t c2 [6];
    s2_t s2 [6];

    fop_t p, q;                         // add operands after SUBR swap
    logic invop, anynan;
    logic sb;
    logic [63:0] acon;
    logic [82:0] kc;
    k5_fprom krom (.i(ib[8:0]), .v(kc));
    logic [127:0] prod;
    logic [63:0] ilow, ihigh;
    assign prod = a1.m * b1.m;
    // Integer multiply
    always_comb begin
        logic [63:0] xa, xb, r;
        logic sg;
        sg = c1.op == F_IMUL;
        case (c1.sz)
            0: begin xa = {{56{sg & ia[7]}}, ia[7:0]}; xb = {{56{sg & ib[7]}}, ib[7:0]}; end
            1: begin xa = {{48{sg & ia[15]}}, ia[15:0]}; xb = {{48{sg & ib[15]}}, ib[15:0]}; end
            default: begin xa = {{32{sg & ia[31]}}, ia}; xb = {{32{sg & ib[31]}}, ib}; end
        endcase
        r = xa * xb;
        case (c1.sz)
            0: begin ilow = {48'b0, r[15:0]}; ihigh = sg ? {64{r[7]}} ^ {{56{r[15]}}, r[15:8]} : {56'b0, r[15:8]}; end
            1: begin ilow = {48'b0, r[15:0]}; ihigh = {48'b0, r[31:16]}; end
            default: begin ilow = {32'b0, r[31:0]}; ihigh = {32'b0, r[63:32]}; end
        endcase
    end

    // Compare
    logic lt, eq;
    always_comb begin
        fop_t y;
        y = b1;
        if (c1.op == F_TST) begin y = '0; y.z = 1; end
        eq = (a1.z && y.z) || (!a1.z && !y.z && a1.s == y.s && a1.e == y.e && a1.m == y.m);
        if (a1.z && y.z) lt = 0;
        else if (a1.z) lt = !y.s;
        else if (y.z) lt = a1.s;
        else if (a1.s != y.s) lt = a1.s;
        else lt = !eq && (({a1.e, a1.m} < {y.e, y.m}) ^ a1.s);
    end

    // Adder
    logic [67:0] mx, my, sum;
    logic [17:0] ed;
    logic asub, asw;
    logic [6:0] alz;
    s2_t add;
    always_comb begin
        p = c1.op == F_SUBR ? b1 : a1; q = c1.op == F_SUBR ? a1 : b1;
        if (c1.op == F_SUB || c1.op == F_SUBR) q.s = !q.s;
        asw = {p.e, p.m} < {q.e, q.m};
        if (asw) {p, q} = {q, p};
        ed = {1'b0, p.e} - {1'b0, q.e};
        mx = {1'b0, p.m, 3'b0};
        my = ed > 66 ? 68'd1 : ({1'b0, q.m, 3'b0} >> ed[6:0]) | 68'(|({1'b0, q.m, 3'b0} & ((68'd1 << ed[6:0]) - 68'd1)));
        asub = p.s != q.s;
        sum = asub ? mx - my : mx + my;
        alz = lzc(sum[66:3]);
        add = '0;
        add.s = p.s;
        if (sum[67]) begin add.m = sum[67:4]; add.g = sum[3]; add.st = |sum[2:0]; add.e = {3'b0, p.e} + 20'd1; end
        else begin
            if (alz == 64) sum = sum << 64; else sum = sum << alz;
            add.m = sum[66:3]; add.g = sum[2]; add.st = |sum[1:0]; add.e = {3'b0, p.e} - 20'(alz);
            if (sum == 0) begin add.sp = 1; add.sv = '{c1.rc == 1, 17'd0, 64'd0}; end
        end
        // Zeros and infinities
        if (a1.z || b1.z) begin
            if (a1.z && b1.z) begin add.sp = 1; add.sv = '{p.s == q.s ? p.s : c1.rc == 1, 17'd0, 64'd0}; end
            else begin add.sp = 0; add.s = asw || !p.z ? p.s : q.s; add.m = p.z ? q.m : p.m; add.e = {3'b0, p.z ? q.e : p.e}; add.g = 0; add.st = 0; end
        end
        if (a1.inf || b1.inf) begin add.sp = 1; add.sv = '{p.inf ? p.s : q.s, 17'h1ffff, 64'h8000000000000000}; end
    end

    // Store formats and conversion to integers share a right shifter.
    logic [63:0] iv, rv;
    logic ig, is, iup, iov;
    always_comb begin
        logic signed [19:0] sh;
        logic [65:0] t, k;
        sh = 20'sd65598 - $signed({3'b0, a1.e});     // 63 - unbiased exponent
        t = {a1.m, 2'b0}; k = 0;
        if (a1.z) begin iv = 0; ig = 0; is = 0; end
        else if (sh <= 0) begin iv = a1.m; ig = 0; is = 0; end
        else if (sh >= 65) begin iv = 0; ig = 0; is = 1; end
        else begin
            k = t >> sh[6:0];
            iv = k[65:2]; ig = k[1]; is = k[0] || |(t & ((66'd1 << sh[6:0]) - 66'd1));
        end
        case (c1.rc)
            0: iup = ig && (is || iv[0]);
            1: iup = a1.s && (ig || is);
            2: iup = !a1.s && (ig || is);
            default: iup = 0;
        endcase
        rv = iv + 64'(iup);
        iov = 0;
        case (c1.op)
            F_IST16: iov = sh < 48 || rv > (a1.s ? 64'h8000 : 64'h7fff);
            F_IST32: iov = sh < 32 || rv > (a1.s ? 64'h80000000 : 64'h7fffffff);
            default: iov = sh < 0 || (rv > (a1.s ? 64'h8000000000000000 : 64'h7fffffffffffffff)) || (iup && rv == 0);
        endcase
        if (a1.z) iov = 0;
    end

    logic signed [19:0] fe;
    logic [63:0] fm;
    logic fz, fi, fpe, fue, foe, fup;
    k5_fround srnd (.s(a1.s), .e({3'b0, a1.e}), .m(a1.m), .g(1'b0), .st(1'b0), .prec(c1.op == F_STS ? 2'd0 : 2'd2), .rc(c1.rc),
                    .emin(c1.op == F_STS ? 20'sd65409 : 20'sd64513), .emax(c1.op == F_STS ? 20'sd65662 : 20'sd66558),
                    .umask(c1.mk[4]), .omask(c1.mk[3]), .eo(fe), .mo(fm), .zero(fz), .inf(fi), .pe(fpe), .ue(fue), .oe(foe), .up(fup));

    logic [16:0] bigexp;
    logic mvraw, araw, krd;
    logic [15:0] bcdh;
    always_comb begin
        logic [6:0] k;
        logic [63:0] v;
        logic two, nanb, une;
        x2 = '0;
        x2.f = fin;
        two = !(c1.op == F_MOV || c1.op == F_CHS || c1.op == F_ABS || c1.op == F_TST || c1.op == F_XAM || c1.op == F_RND || c1.op == F_SQRT ||
                c1.op == F_XEXP || c1.op == F_XSIG || (c1.op >= F_STS && c1.op <= F_IST64) || c1.op == F_ILD || c1.op == F_LDC || c1.op == F_BLD ||
                c1.op == F_BST || c1.op == F_BSTH);
        anynan = a1.nan || (two && b1.nan);
        une = a1.uns || (two && b1.uns);
        nanb = 0; bigexp = 0; v = 0; k = 0; acon = 0; sb = a1.s ^ b1.s;
        invop = 0;
        // Default arithmetic path
        case (c1.op)
            F_ADD, F_SUB, F_SUBR: begin
                x2 = add; x2.f = fin;
                invop = a1.inf && b1.inf && (a1.s ^ b1.s ^ (c1.op != F_ADD));
            end
            F_MUL, F_MULL: begin
                x2.s = sb;
                x2.e = $signed({3'b0, a1.e}) + $signed({3'b0, b1.e}) - 20'sd65535 + 20'(prod[127]);
                if (prod[127]) {x2.m, x2.g} = prod[127:63]; else {x2.m, x2.g} = prod[126:62];
                x2.st = prod[127] ? |prod[62:0] : |prod[61:0];
                invop = (a1.z && b1.inf) || (a1.inf && b1.z);
                if (a1.z || b1.z) begin x2.sp = 1; x2.sv = '{sb, 17'd0, 64'd0}; end
                if (a1.inf || b1.inf) begin x2.sp = 1; x2.sv = '{sb, 17'h1ffff, 64'h8000000000000000}; end
                if (c1.op == F_MULL) begin          // exact rounding error of the product
                    v = prod[127] ? prod[63:0] : {prod[62:0], 1'b0};
                    if (x2.g && (|v[62:0] || x2.m[0])) begin v = -v; x2.s = !sb; end
                    k = lzc(v);
                    x2.e = x2.e - 20'sd64 - 20'(k); x2.m = v << k; x2.g = 0; x2.st = 0; x2.full = 1;
                    if (v == 0) begin x2.sp = 1; x2.sv = '0; end
                end
            end
            F_ILD: begin
                v = c1.cc == 6 ? b1.m : c1.cc == 5 ? {{48{b1.m[15]}}, b1.m[15:0]} : {{32{b1.m[31]}}, b1.m[31:0]};
                x2.s = v[63];
                if (v[63]) v = -v;
                k = lzc(v);
                x2.m = v << k; x2.e = 20'sd65598 - 20'(k); x2.full = 1;
                if (v == 0) begin x2.sp = 1; x2.sv = '0; end
            end
            F_RND: begin
                x2.s = a1.s; k = lzc(rv);
                x2.m = rv << k; x2.e = 20'sd65598 - 20'(k); x2.full = 1;
                if (iup && rv == 0) begin x2.m = 64'h8000000000000000; x2.e = 20'sd65599; end
                else if (rv == 0) begin x2.sp = 1; x2.sv = '{a1.s, 17'd0, 64'd0}; end
                if (a1.inf || a1.z || a1.e > 17'd65598) begin x2.sp = 1; x2.sv = {a1.s, a1.e, a1.m}; end
                else begin x2.ex[5] = ig || is; x2.c1 = iup; end
            end
            F_SCALE: begin
                x2.s = a1.s; x2.m = a1.m; x2.full = 1;
                bigexp = b1.e > 17'd65551 ? 17'h1ffff : 17'(b1.m >> (17'd65598 - b1.e));
                if (b1.z || b1.e < 17'd65535) bigexp = 0;
                x2.e = {3'b0, a1.e} + (b1.s ? -20'(bigexp) : 20'(bigexp));
                if (a1.z) begin x2.sp = 1; x2.sv = '{a1.s, 17'd0, 64'd0}; end
                if (a1.inf) begin x2.sp = 1; x2.sv = '{a1.s, 17'h1ffff, 64'h8000000000000000}; end
                if (b1.inf) begin
                    x2.sp = 1;
                    x2.sv = b1.s ? '{a1.s, 17'd0, 64'd0} : '{a1.s, 17'h1ffff, 64'h8000000000000000};
                    invop = b1.s ? a1.inf : a1.z;
                    if (!b1.s && a1.inf) x2.sv = '{a1.s, 17'h1ffff, 64'h8000000000000000};
                end
            end
            F_XEXP: begin
                v = 64'($signed({47'b0, a1.e}) - 64'sd65535);
                x2.s = v[63]; if (v[63]) v = -v;
                k = lzc(v); x2.m = v << k; x2.e = 20'sd65598 - 20'(k); x2.full = 1;
                if (v == 0) begin x2.sp = 1; x2.sv = '0; end
                if (a1.inf) begin x2.sp = 1; x2.sv = '{1'b0, 17'h1ffff, 64'h8000000000000000}; end
                if (a1.z) begin x2.sp = 1; x2.sv = '{1'b1, 17'h1ffff, 64'h8000000000000000}; x2.ex[2] = 1; end
            end
            F_XSIG: begin
                x2.sp = 1; x2.sv = '{a1.s, a1.z || a1.inf ? a1.e : 17'h0ffff, a1.m};
            end
            F_IMUL, F_UMUL: begin
                x2.raw = 1; x2.rlo = ilow[31:0]; x2.rhi = ihigh[31:0];
                x2.f[F_CF] = c1.op == F_UMUL ? ihigh[31:0] != 0 :
                             c1.sz == 0 ? ihigh != 0 : c1.sz == 1 ? ihigh[15:0] != {16{ilow[15]}} : ihigh[31:0] != {32{ilow[31]}};
                x2.f[F_OF] = x2.f[F_CF];
                x2.f[F_SF] = c1.sz == 0 ? ilow[7] : c1.sz == 1 ? ilow[15] : ilow[31];
                x2.f[F_ZF] = 0; x2.f[F_AF] = 0; x2.f[F_PF] = ~^ilow[7:0];
            end
            F_IST16, F_IST32, F_IST64: begin
                x2.raw = 1;
                v = a1.s ? -rv : rv;
                if (iov || a1.inf || a1.nan || a1.uns) begin invop = 1; v = c1.op == F_IST16 ? 64'h8000 : c1.op == F_IST32 ? 64'h80000000 : 64'h8000000000000000; end
                else begin x2.ex[5] = ig || is; x2.c1 = iup; end
                x2.rlo = c1.op == F_IST16 ? {16'b0, v[15:0]} : v[31:0]; x2.rhi = v[63:32];
            end
            F_FLG: begin                // result of a transcendental: exponent range and inexact when A is not 0
                x2.s = b1.s; x2.e = {3'b0, b1.e}; x2.m = b1.m; x2.st = !a1.z; x2.full = 1;
                if (b1.z || b1.inf || b1.nan || c1.cc == 2) begin x2.sp = 1; x2.sv = '{b1.s, b1.e, b1.m}; end
                x2.cc = c1.cc == 1 ? 3'b010 : c1.cc == 2 ? 3'b011 : 3'b000;        // clear or set C2
            end
            F_CLS: begin                // operand classes for the microcode
                x2.raw = 1; x2.ex[1] = a1.den || b1.den;
                x2.rlo = {15'b0, c1.ed, 3'b0, b1.s, b1.den, b1.nan || b1.uns || c1.eb, b1.inf, b1.z,
                          3'b0, a1.s, a1.den, a1.nan || a1.uns || c1.ea, a1.inf, a1.z};
            end
            // ---- detect pipe
            F_MOV: begin
                x2.sp = 1; x2.sv = '{b1.s, b1.e, b1.m};
                if (c1.cc == 1 || c1.cc == 2) begin    // conversions check their operand
                    if (b1.snan) begin x2.sv = quiet(b1); x2.ex[0] = 1; end
                    x2.ex[1] = b1.den;
                end
                if (b1.den && b1.e == 17'h0c001 && b1.m[63]) x2.sv.e = mvraw ? 17'd0 : b1.e;
            end
            F_CHS, F_ABS: begin
                x2.sp = 1; x2.sv = '{c1.op == F_CHS && !a1.s, a1.den && araw ? 17'd0 : a1.e, a1.m};
            end
            F_LDC: begin
                x2.sp = 1; x2.sv = kc[81:0];
                // The rounding control applies to the irrational constants.
                if (!c1.um && kc[82] && c1.rc != 0) begin
                    if (c1.rc == 2) x2.sv.m = kc[63:0] + 64'(!krd);
                    else x2.sv.m = kc[63:0] - 64'(krd);
                end
            end
            F_COM, F_UCOM, F_TST: begin
                x2.ccv = 1;
                x2.cc = lt ? 3'b001 : eq ? 3'b100 : 3'b000;
                if (anynan || une) begin x2.cc = 3'b111; x2.ex[0] = c1.op != F_UCOM || a1.snan || b1.snan || une; end
                else x2.ex[1] = a1.den || (c1.op != F_TST && b1.den);
            end
            F_XAM: begin
                x2.ccv = 1; x2.c1 = a1.s;
                x2.cc = c1.ea ? 3'b101 : a1.uns ? 3'b000 : a1.nan ? 3'b001 : a1.inf ? 3'b011 : a1.z ? 3'b100 : a1.den ? 3'b110 : 3'b010;
            end
            F_STS, F_STD: begin
                x2.raw = 1;
                if (a1.z || a1.inf) begin fmt_sp(a1, c1.op == F_STD, x2.rhi, x2.rlo); end
                else if (a1.nan) begin fmt_sp(fop_t'({quiet(a1), 6'b0}), c1.op == F_STD, x2.rhi, x2.rlo); x2.ex[0] = a1.snan; end
                else if (a1.uns) begin invop = 1; fmt_sp(fop_t'({INDEF, 6'b0}), c1.op == F_STD, x2.rhi, x2.rlo); end
                else begin
                    fmt_nm(c1.op == F_STD, x2.rhi, x2.rlo);
                    x2.ex[5] = fpe; x2.ex[4] = fue; x2.ex[3] = foe; x2.ex[1] = 0; x2.c1 = fup;
                end
            end
            F_STXM: begin
                x2.raw = 1;
                v = a1.den && !araw ? a1.m >> (17'h0c001 - a1.e) : a1.m;
                x2.rlo = v[31:0]; x2.rhi = v[63:32];
            end
            F_STXE: begin
                x2.raw = 1;
                x2.rlo = {16'b0, a1.s, a1.e == 17'h1ffff ? 15'h7fff : a1.den ? 15'd0 : a1.uns || a1.z ? a1.e[14:0] : 15'(a1.e - 17'h0c000)};
            end
            F_BSTH: begin x2.raw = 1; x2.rlo = {16'b0, bcdh}; end
            default: ;
        endcase
        // Exceptions found before the operation, in priority order
        if (!x2.raw && c1.op != F_XAM && c1.op != F_MOV && c1.op != F_CHS && c1.op != F_ABS && c1.op != F_LDC && c1.op != F_COM && c1.op != F_UCOM &&
            c1.op != F_TST && c1.op != F_ILD && c1.op != F_BLD && c1.op != F_FLG) begin
            if (une || (invop && !anynan)) begin x2.ex = 6'd1; x2.sp = 1; x2.sv = INDEF; x2.c1 = 0; end
            else if (anynan) begin
                x2.ex = 0; x2.ex[0] = a1.snan || (two && b1.snan); x2.sp = 1; x2.c1 = 0;
                if (!a1.nan) nanb = 1;
                else if (!(two && b1.nan)) nanb = 0;
                else if (a1.snan != b1.snan) nanb = a1.snan;
                else if (a1.m[61:0] != b1.m[61:0]) nanb = b1.m[61:0] > a1.m[61:0];
                else nanb = a1.s;
                x2.sv = quiet(nanb ? b1 : a1);
            end else x2.ex[1] = (a1.den && c1.op != F_BST) || (two && b1.den);
        end else if (invop) begin x2.ex = 6'd1; x2.c1 = 0; end
        // Stack faults
        if ((c1.ea && c1.op != F_XAM) || c1.eb || c1.ed) begin
            x2.ex = 6'd1; x2.sf = 1; x2.c1 = c1.ed && !c1.eb && !(c1.ea && c1.op != F_XAM); x2.sp = 1; x2.sv = INDEF;
            if (x2.ccv) x2.cc = 3'b111;
            if (x2.raw) case (c1.op)
                F_STS: x2.rlo = 32'hffc00000;
                F_STD: {x2.rhi, x2.rlo} = 64'hfff8000000000000;
                F_IST16: x2.rlo = 32'h8000;
                F_IST32: x2.rlo = 32'h80000000;
                F_IST64: {x2.rhi, x2.rlo} = 64'h8000000000000000;
                F_STXM: {x2.rhi, x2.rlo} = 64'hc000000000000000;
                F_STXE: x2.rlo = 32'hffff;
                default: ;
            endcase
        end
        // Without a remainder C2 is cleared, so that reduction loops end.
        if ((c1.op == F_REM || c1.op == F_REM1) && x2.sp) x2.cc = 3'b010;
        if (c1.um) begin x2.ex = 0; x2.sf = 0; end
    end
    assign krd = kc[82] && ib[8:0] != 1;        // the nearest value of log2(10) is below, the others above
    // Pseudo-denormals keep their raw exponent.
    always_ff @(posedge clk) if (pop) begin mvraw <= bv.e[16:15] == 0; araw <= av.e[16:15] == 0; end

    task automatic fmt_sp(input fop_t v, input logic d, output logic [31:0] h, output logic [31:0] l);
        if (d) {h, l} = {v.s, v.z ? 11'd0 : 11'h7ff, v.m[62:11]};
        else begin h = 0; l = {v.s, v.z ? 8'd0 : 8'hff, v.m[62:40]}; end
    endtask
    task automatic fmt_nm(input logic d, output logic [31:0] h, output logic [31:0] l);
        logic [63:0] m;
        logic [19:0] e;
        h = 0; l = 0;
        if (d) begin
            m = fe < 20'sd64513 ? fm >> (20'sd64513 - fe) : fm;
            e = fe < 20'sd64513 ? 20'd0 : 20'(fe - 20'sd64512);
            {h, l} = fz ? {a1.s, 63'd0} : fi ? {a1.s, 11'h7ff, 52'd0} : {a1.s, e[10:0], m[62:11]};
        end else begin
            m = fe < 20'sd65409 ? fm >> (20'sd65409 - fe) : fm;
            e = fe < 20'sd65409 ? 20'd0 : 20'(fe - 20'sd65408);
            l = fz ? {a1.s, 31'd0} : fi ? {a1.s, 8'hff, 23'd0} : {a1.s, e[7:0], m[62:40]};
        end
    endtask

    // ------------------------------------------------------------------
    // Iterative unit: one quotient, root, remainder or BCD step per clock
    typedef enum logic [2:0] {I_IDLE, I_RUN, I_DONE} ist_t;
    ist_t is1;
    ctl_t ci;
    s2_t si;
    logic [6:0] icnt;
    logic [66:0] irem, idiv;
    logic [65:0] iq;
    logic [131:0] irad;
    logic [79:0] ibcd;
    logic isign, iodd, ipart;
    logic [16:0] ibe;
    logic iskip;
    logic [67:0] trial, rtrial;
    logic wasiter;
    assign wasiter = c1.v && (c1.op == F_DIV || c1.op == F_DIVR || c1.op == F_SQRT || c1.op == F_REM || c1.op == F_REM1 || c1.op == F_BLD || c1.op == F_BST);
    assign busy = wasiter || is1 != I_IDLE;
    fop_t n1, m1;                       // dividend and divisor
    assign n1 = c1.op == F_DIVR ? b1 : a1;
    assign m1 = c1.op == F_DIVR ? a1 : b1;
    assign trial = {1'b0, irem} - {1'b0, idiv};
    assign rtrial = {irem[65:0], irad[131:130]} - {iq, 2'b01};
    function automatic logic [79:0] dabble(input logic [79:0] v, input logic i);
        logic [79:0] t;
        for (int k = 0; k < 20; k++) t[4*k +: 4] = v[4*k +: 4] > 4 ? v[4*k +: 4] + 4'd3 : v[4*k +: 4];
        return {t[78:0], i};
    endfunction
    logic signed [17:0] dexp;
    assign dexp = $signed({1'b0, a1.e}) - $signed({1'b0, b1.e});
    s2_t idn;                           // finished result
    always_comb begin
        logic [6:0] k;
        logic [65:0] r;
        logic [2:0] qx;
        logic [64:0] rr;
        logic neg;
        idn = si; k = 0; r = 0; qx = 0; rr = 0; neg = 0;
        if (!iskip) case (ci.op)
            F_DIV, F_DIVR, F_SQRT: begin
                idn.m = iq[65:2]; idn.g = iq[1]; idn.st = iq[0] || irem != 0;
                if (!iq[65]) begin idn.m = iq[64:1]; idn.g = iq[0]; idn.st = irem != 0; idn.e = si.e - 20'sd1; end
            end
            F_REM, F_REM1: begin
                r = irem[65:0]; qx = iq[2:0]; neg = 0;
                if (ci.op == F_REM1 && !ipart) begin
                    rr = {r[63:0], 1'b0};
                    if (iodd ? r > {2'b0, idiv[63:0]} : rr > {1'b0, idiv[63:0]} || (rr == {1'b0, idiv[63:0]} && iq[0])) begin
                        r = iodd ? {1'b0, idiv[63:0], 1'b0} - r : {2'b0, idiv[63:0]} - r; qx = qx + 1; neg = 1;
                    end
                end
                k = lzc(r[64] ? r[64:1] : r[63:0]);
                idn.s = isign ^ neg;
                idn.m = r[64] ? r[64:1] : r[63:0] << k;
                idn.e = $signed({3'b0, ibe}) - (r[64] ? -20'sd1 : 20'(k)) - 20'(iodd);
                idn.full = 1; idn.ccv = 1;
                if (r == 0) begin idn.sp = 1; idn.sv = '{isign, 17'd0, 64'd0}; end
                idn.cc = ipart ? 3'b010 : {qx[0], 1'b0, qx[2]};
                idn.c1 = !ipart && qx[1];
                // cc is {C3, C2, C0}: C0 = Q2, C3 = Q1, C1 = Q0
                if (!ipart) begin idn.cc = {qx[1], 1'b0, qx[2]}; idn.c1 = qx[0]; end
            end
            F_BLD: begin
                k = lzc(iq[63:0]);
                idn.s = isign; idn.m = iq[63:0] << k; idn.e = 20'sd65598 - 20'(k); idn.full = 1;
                if (iq[63:0] == 0) begin idn.sp = 1; idn.sv = '{isign, 17'd0, 64'd0}; end
            end
            F_BST: begin idn.raw = 1; idn.rlo = ibcd[31:0]; idn.rhi = ibcd[63:32]; end
            default: ;
        endcase
    end
    always_ff @(posedge clk) begin
        case (is1)
            I_IDLE: if (wasiter && !(flush && kill[c1.tl])) begin
                is1 <= I_RUN; ci <= c1; si <= x2; iskip <= x2.sp; iq <= 0; ibcd <= 0; ipart <= 0; iodd <= 0;
                isign <= c1.op == F_BLD ? a1.m[15] : a1.s; ibe <= b1.e;
                irem <= {3'b0, n1.m}; idiv <= {3'b0, m1.m}; icnt <= 66;
                case (c1.op)
                    F_DIV, F_DIVR: begin
                        si.s <= sb; si.e <= $signed({3'b0, n1.e}) - $signed({3'b0, m1.e}) + 20'sd65535;
                        if (!x2.sp) begin
                            if ((n1.z && m1.z) || (n1.inf && m1.inf)) begin iskip <= 1; si.sp <= 1; si.sv <= INDEF; si.ex <= c1.um ? 6'd0 : 6'd1; end
                            else if (n1.inf || m1.z) begin
                                iskip <= 1; si.sp <= 1; si.sv <= '{sb, 17'h1ffff, 64'h8000000000000000};
                                if (m1.z && !n1.inf && !c1.um) si.ex <= 6'd4;     // before a denormal operand
                            end else if (n1.z || m1.inf) begin iskip <= 1; si.sp <= 1; si.sv <= '{sb, 17'd0, 64'd0}; end
                        end
                    end
                    F_SQRT: begin
                        si.s <= 0; si.e <= 20'((21'({4'b0, a1.e}) + 21'd65535) >> 1);
                        // Odd unbiased exponents shift the significand left.
                        irad <= a1.e[0] ? {1'b0, a1.m, 67'b0} : {a1.m, 68'b0};
                        irem <= 0;
                        if (!x2.sp) begin
                            if (a1.z || (a1.inf && !a1.s)) begin iskip <= 1; si.sp <= 1; si.sv <= '{a1.s, a1.e, a1.m}; end
                            else if (a1.s) begin iskip <= 1; si.sp <= 1; si.sv <= INDEF; si.ex <= c1.um ? 6'd0 : 6'd1; end
                        end
                    end
                    F_REM, F_REM1: begin
                        if (!x2.sp) begin
                            if (a1.inf || b1.z) begin iskip <= 1; si.sp <= 1; si.sv <= INDEF; si.ex <= 6'd1; si.cc <= 3'b010; end
                            else if (a1.z || b1.inf || dexp < (c1.op == F_REM1 ? -18'sd1 : 18'sd0)) begin
                                iskip <= 1; si.ccv <= 1; si.cc <= 0; si.full <= 1; si.s <= a1.s; si.m <= a1.m; si.e <= {3'b0, a1.e};
                                if (a1.z) begin si.sp <= 1; si.sv <= '{a1.s, a1.e, a1.m}; end
                            end else if (dexp == -18'sd1) begin iodd <= 1; icnt <= 0; end
                            else if (dexp < 64) icnt <= dexp[6:0] + 7'd1;
                            else begin
                                ipart <= 1; icnt <= 7'd33 + {2'b0, dexp[4:0]};
                                ibe <= a1.e - 17'(7'd32 + {2'b0, dexp[4:0]});
                            end
                        end
                    end
                    F_BLD: begin icnt <= 18; ibcd <= {a1.m[7:0], b1.m, 8'b0}; end
                    default: begin              // F_BST
                        icnt <= 64; iq <= {2'b0, rv};
                        bcdh <= 16'hffff; si.raw <= 1; si.rhi <= 32'hc0000000; si.rlo <= 0;
                        if (x2.sf || a1.inf || a1.nan || a1.uns || (!a1.z && (a1.e > 17'd65594 || rv > 64'd999999999999999999))) begin
                            iskip <= 1; si.ex <= 6'd1; si.sf <= x2.sf;
                        end else begin iskip <= 0; si.ex[5] <= ig || is; si.c1 <= iup; end
                    end
                endcase
            end
            I_RUN: if (icnt == 0 || iskip) is1 <= I_DONE;
            else begin
                icnt <= icnt - 7'd1;
                case (ci.op)
                    F_DIV, F_DIVR, F_REM, F_REM1: begin
                        iq <= {iq[64:0], !trial[67]};
                        irem <= trial[67] ? irem : trial[66:0];
                        if (icnt != 1 || ci.op == F_DIV || ci.op == F_DIVR) irem <= trial[67] ? {irem[65:0], 1'b0} : {trial[65:0], 1'b0};
                    end
                    F_SQRT: begin
                        irad <= {irad[129:0], 2'b0};
                        iq <= {iq[64:0], !rtrial[67]};
                        irem <= rtrial[67] ? {irem[64:0], irad[131:130]} : rtrial[66:0];
                    end
                    F_BLD: begin iq <= iq * 66'd10 + 66'(ibcd[79:76]); ibcd <= {ibcd[75:0], 4'b0}; end
                    default: begin ibcd <= dabble(ibcd, iq[63]); iq <= {iq[64:0], 1'b0}; end
                endcase
            end
            I_DONE: begin
                is1 <= I_IDLE;
                if (ci.op == F_BST && !iskip) bcdh <= {isign, 7'b0, ibcd[71:64]};
            end
            default: is1 <= I_IDLE;
        endcase
        if (!rst_n || (flush && is1 != I_IDLE && kill[ci.tl])) is1 <= I_IDLE;
    end

    // ------------------------------------------------------------------
    // E3: rounding, then the result register. s2[k] waits k clocks.
    logic [2:0] slot;
    logic fmv;
    always_comb begin
        case (c1.op)
            F_ILD: slot = 1;
            F_MUL: slot = a1.m[31:0] == 0 || b1.m[31:0] == 0 ? 3'd1 : 3'd3;
            F_MULL, F_SCALE: slot = 3;
            F_RND: slot = 4;
            F_XEXP, F_XSIG: slot = 5;
            default: slot = 0;
        endcase
        case (c1.op)
            F_MOV, F_CHS, F_ABS, F_COM, F_UCOM, F_TST, F_XAM, F_STS, F_STD, F_STXM, F_STXE, F_LDC, F_BSTH, F_CLS: fmv = 1;
            default: fmv = 0;
        endcase
    end
    always_ff @(posedge clk) begin
        for (int k = 0; k < 6; k++) begin
            if (k < 5) begin c2[k] <= c2[k + 1]; s2[k] <= s2[k + 1]; if (flush && kill[c2[k + 1].tl]) c2[k].v <= 0; end
            else c2[k].v <= 0;
        end
        if (c1.v && !fmv && !wasiter) begin
            c2[slot] <= c1; s2[slot] <= x2;
            if (flush && kill[c1.tl]) c2[slot].v <= 0;
        end
        if (is1 == I_DONE) begin c2[0] <= ci; s2[0] <= idn; if (flush && kill[ci.tl]) c2[0].v <= 0; end
        if (!rst_n) for (int k = 0; k < 6; k++) c2[k].v <= 0;
    end
    logic signed [19:0] re;
    logic [63:0] rm;
    logic rz, ri, rpe, rue, roe, rup;
    logic internal;
    assign internal = c2[0].um;
    assign d2 = s2[0];
    k5_fround rnd (.s(d2.s), .e(d2.e), .m(d2.m), .g(d2.g), .st(d2.st), .prec(d2.full ? 2'd3 : c2[0].pc), .rc(c2[0].rc),
                   .emin(internal ? 20'sd32768 : EMINX), .emax(internal ? 20'sd131070 : EMAXX), .umask(c2[0].mk[4]), .omask(c2[0].mk[3]),
                   .eo(re), .mo(rm), .zero(rz), .inf(ri), .pe(rpe), .ue(rue), .oe(roe), .up(rup));

    // Result register
    logic ov;
    ctl_t oc;
    s2_t o;
    fv_t of;
    logic [5:0] oex;
    logic oc1;
    always_ff @(posedge clk) begin
        ov <= 0;
        if (c1.v && fmv) begin
            ov <= !(flush && kill[c1.tl]); oc <= c1; o <= x2; of <= x2.sv; oex <= x2.ex; oc1 <= x2.c1;
        end else if (c2[0].v) begin
            ov <= !(flush && kill[c2[0].tl]); oc <= c2[0]; o <= d2; oex <= d2.ex; oc1 <= d2.c1; of <= d2.sv;
            if (!d2.sp && !d2.raw) begin
                of <= rz || (internal && re < 20'sd32768) ? '{d2.s, 17'd0, 64'd0} : ri ? '{d2.s, 17'h1ffff, 64'h8000000000000000} : '{d2.s, re[16:0], rm};
                if (!c2[0].um) begin
                    oex <= d2.ex | {rpe, rue, roe, 3'b0};
                    if (c2[0].op != F_RND && c2[0].op != F_REM && c2[0].op != F_REM1) oc1 <= rup;
                end
            end
        end
        if (!rst_n) ov <= 0;
    end
    logic isstore, abort, nost, pre, rem;
    logic [2:0] cc;
    always_comb begin
        isstore = oc.op == F_STS || oc.op == F_STD;
        // ASSUMPTION A17: an unmasked overflow or underflow on a store sets neither PE nor C1.
        nost = isstore && |(oex[4:3] & ~oc.mk[4:3]);     // nothing stored, so nothing was rounded either
        // ASSUMPTION A26: found before the operation, which then does not take place and sets no other flag.
        // FLD of a single or double denormal loads its value nevertheless.
        pre = |(oex[2:0] & ~oc.mk[2:0]) && !(oc.op == F_MOV && !oex[0]);
        abort = pre || nost;
        rem = pre && (oc.op == F_REM || oc.op == F_REM1);
        cc = rem ? 3'b010 : o.cc;              // it only clears C2
        rl = '0; rh = '0;
        rl.v = ov; rl.tag = oc.tl; rl.fp = !o.raw;
        rh.v = ov; rh.tag = oc.th; rh.fp = !o.raw;
        {rh.d, rl.d} = of;
        if (o.raw) begin rl.d = {9'b0, o.rlo}; rh.d = {9'b0, o.rhi}; end
        rh.f = o.f; rl.f = o.f;
        rh.fx = {abort, !oc.um, o.ccv && !rem, cc[2], cc[1], oc1 && !nost && (!pre || o.sf), cc[0], o.sf, oex[5] && !nost && !pre, oex[4:3] & {2{!pre}}, oex[2:0]};
        if (oc.op == F_IMUL || oc.op == F_UMUL) rh.fx = 0;
    end
endmodule
