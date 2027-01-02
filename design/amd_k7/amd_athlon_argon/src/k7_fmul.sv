// FMUL: multiplication in four clocks; division and square root, which use the same multiplier again and again (specification 13.5, 13.6).
//
// Factors have 76 bits and the value M * 2^E with M from 1 to 2. Inside a division only the significands are iterated; E is then a number
// around 0, and sign and exponent of the result go past the multiplier.
module k7_fmul
    import k7_pkg::*;
(
    input  logic       clk, rst_n,
    input  logic       v,                       // in FEXE1
    input  fx_t        x,
    input  fcw_t       cw,
    input  kill_t      kill,
    // To the scheduler: the FEXE1 two clocks later belongs to the division; the result comes from that multiplication
    output logic       take, take_end,
    output tag_t       take_tag,
    output logic       take_dv,
    output preg_t      take_d,
    output logic       busy,
    output fout_t      out                      // in FEXE4
);
    typedef logic [75:0] man_t;
    typedef struct packed {logic signed [2:0] e; man_t m;} val_t;       // 1 <= m < 2
    // What becomes of a product: a result; d, n, t of the iteration; the quotient with one more bit; the sign of the remainder
    typedef enum logic [2:0] {M_MUL, M_D, M_N, M_T, M_DS, M_NS, M_LAST, M_BACK} use_t;
    typedef struct packed {
        logic        v;
        use_t        u;
        tag_t        tag;
        logic        dv;
        preg_t       d;
        logic        hit;                       // the result is known
        freg_t       r;
        fst_t        st;
        logic        de, s;
        logic [17:0] e;                         // of the result, if the product is below 2
        logic [1:0]  p;
        logic signed [2:0] x;                   // of an iteration
        logic [75:0] q;                         // BACK: what was multiplied
    } ctl_t;

    // ---- Operands that need no multiplier ----
    fnum_t a, b;
    logic  hit, de, root, div;
    freg_t r0;
    fst_t  s0;
    logic  sq, pow2;
    logic [17:0] e0;
    always_comb begin
        logic ie, ze, nan;
        a    = fnum(x.a);
        b    = fnum(x.b);
        root = x.fop == F_SQRT;
        div  = x.fop == F_DIV || root;
        sq   = a.s ^ b.s;
        if (root) sq = 1'b0;
        ie   = x.su || (x.au && a.bad) || (x.bu && b.bad);
        nan  = (x.au && a.nan) || (x.bu && b.nan);
        ze   = 1'b0;
        hit  = 1'b1;
        r0   = FINDEF;
        if (ie) ;
        else if (nan) begin r0 = nan_of(a, b, x.au, x.bu); ie = (x.au && a.snan) || (x.bu && b.snan); end
        else if (root) begin
            if (b.zero || (b.inf && !b.s)) r0 = x.b;
            else if (b.s) ie = 1'b1;
            else hit = 1'b0;
        end else if (x.fop == F_DIV) begin
            ie = (a.inf && b.inf) || (a.zero && b.zero);
            ze = b.zero && !a.inf && !a.zero;
            if (ie) ;
            else if (a.inf || b.zero) r0 = finf(sq);
            else if (a.zero || b.inf) r0 = fzero(sq);
            else hit = 1'b0;
        end else begin
            ie = (a.inf && b.zero) || (a.zero && b.inf);
            if (ie) ;
            else if (a.inf || b.inf) r0 = finf(sq);
            else if (a.zero || b.zero) r0 = fzero(sq);
            else hit = 1'b0;
        end
        de = !ie && !nan && !ze && ((x.au && a.den) || (x.bu && b.den));
        if (ie && !nan) r0 = FINDEF;
        s0 = fst_pre(x.su, 1'b0, ze, de, ie, cw.m);
        // Exponents. The bias is odd, so a root of an even power has an odd exponent
        e0 = root ? 18'((19'(b.e) + 19'(FBIAS) - 19'(!b.e[0])) >> 1) : x.fop == F_DIV ? a.e - b.e + FBIAS : a.e + b.e - FBIAS;
        pow2 = !root && b.m[66:0] == '0;
    end

    // ---- The state machine: clock 1 is the FEXE1 of the instruction ----
    typedef enum logic [3:0] {J_NONE, J_D0, J_N0, J_D, J_N, J_T0, J_E0, J_NS, J_T, J_E, J_LAST, J_LAST1, J_BACK} job_t;
    function automatic job_t job(logic [5:0] c, logic rt, easy, logic [1:0] p);
        job_t j;
        j = J_NONE;
        if (rt && !easy) begin
            unique case (c)
                6'd4:    j = J_T0;
                6'd5:    j = J_E0;
                6'd8:    j = J_NS;
                6'd12:   j = p == 2'd0 ? J_LAST : J_T;
                6'd13:   if (p != 2'd0) j = J_E;
                6'd16:   j = p == 2'd0 ? J_BACK : J_NS;
                6'd20:   if (p != 2'd0) j = p == 2'd1 ? J_LAST : J_T;
                6'd21:   if (p[1]) j = J_E;
                6'd24:   if (p != 2'd0) j = p == 2'd1 ? J_BACK : J_NS;
                6'd28:   if (p[1]) j = J_LAST;
                6'd32:   if (p[1]) j = J_BACK;
                default: ;
            endcase
        end else if (easy) begin
            if (c == 6'd4) j = J_LAST1;
            if (c == 6'd8) j = J_BACK;
        end else
            unique case (c)
                6'd4:    j = J_D0;
                6'd5:    j = J_N0;
                6'd8:    if (p != 2'd0) j = J_D;
                6'd9:    j = p == 2'd0 ? J_LAST : J_N;
                6'd12:   if (p[1]) j = J_D;
                6'd13:   j = p == 2'd0 ? J_BACK : p == 2'd1 ? J_LAST : J_N;
                6'd17:   if (p != 2'd0) j = p == 2'd1 ? J_BACK : J_LAST;
                6'd21:   if (p[1]) j = J_BACK;
                default: ;
            endcase
        return j;
    endfunction
    logic        run, open_;                    // it works; no other one may start
    logic [5:0]  c;
    ctl_t        me;
    logic        rt, easy, odd, start, gone;
    man_t        ma, mb;
    val_t        d, n, t, r, q;                 // results of the iteration
    logic [15:0] f;
    job_t        now, soon;
    assign start = v && div && !killed(x.tag, kill);
    assign gone  = killed(me.tag, kill);
    k7_fest u_est (.clk, .root(start ? root : rt), .odd(start ? !b.e[0] : odd), .b(start ? b.m[66:52] : mb[74:60]), .f);
    assign now  = run ? job(c, rt, easy, me.p) : J_NONE;
    assign soon = run ? job(c + 6'd2, rt, easy, me.p) : J_NONE;
    assign take = soon != J_NONE && !gone;
    assign take_end = soon == J_BACK;
    assign {take_tag, take_dv, take_d} = {me.tag, me.dv, me.d};
    assign busy = (v && div) || (run && open_);
    always_ff @(posedge clk) begin
        c <= c + 6'd1;
        if (now == J_BACK || gone) run <= 1'b0;
        if (soon == J_BACK) open_ <= 1'b0;
        if (start) begin
            run <= 1'b1; open_ <= 1'b1; c <= 6'd2;
            rt <= root; easy <= hit || pow2; odd <= !b.e[0];
            // For a root, the operand takes the place of the dividend
            ma <= root ? {b.m, 8'd0} : {a.m, 8'd0};
            mb <= {b.m, 8'd0};
            me <= '{v: 1'b1, u: M_MUL, tag: x.tag, dv: x.dv, d: x.d, hit: hit, r: r0, st: s0, de: de, s: sq, e: e0, p: fprec(cw.pc), x: '0, q: '0};
        end
        if (!rst_n) run <= 1'b0;
    end

    // ---- FEXE1: the factors; three times the first; digits of the second ----
    ctl_t        c1, q1, q2, q3;
    val_t        fa, fb;
    logic [77:0] three;
    logic [25:0][3:0] dig;                      // minus, magnitude 0 to 4; minus 0 is 0, too
    always_comb begin
        val_t x0, va, vb, one;
        one = '{e: 3'sd0, m: {1'b1, 75'd0}};
        x0  = '{e: -3'sd1, m: {1'b1, f, 59'd0}};
        va  = '{e: rt && odd ? 3'sd1 : 3'sd0, m: ma};
        vb  = '{e: 3'sd0, m: mb};
        fa  = '{e: 3'sd0, m: {a.m, 8'd0}};
        fb  = '{e: 3'sd0, m: {b.m, 8'd0}};
        c1  = '{v: v && x.fop == F_MUL && !killed(x.tag, kill), u: M_MUL, tag: x.tag, dv: x.dv, d: x.d, hit: hit, r: r0, st: s0, de: de, s: sq, e: e0,
                p: fprec(cw.pc), x: '0, q: '0};
        if (now != J_NONE) begin
            c1 = me;
            c1.v = !gone;
        end
        unique case (now)
            J_D0:    begin fa = x0; fb = vb;  c1.u = M_D; end
            J_N0:    begin fa = x0; fb = va;  c1.u = M_N; end
            J_D:     begin fa = d;  fb = r;   c1.u = M_D; end
            J_N:     begin fa = n;  fb = r;   c1.u = M_N; end
            J_T0:    begin fa = x0; fb = x0;  c1.u = M_T; end
            J_E0:    begin fa = x0; fb = va;  c1.u = M_DS; end
            J_NS:    begin fa = c == 6'd8 ? va : n; fb = t; c1.u = M_NS; end
            J_T:     begin fa = r;  fb = r;   c1.u = M_T; end
            J_E:     begin fa = d;  fb = r;   c1.u = M_DS; end
            J_LAST:  begin fa = rt ? d : n; fb = r; c1.u = M_LAST; end
            J_LAST1: begin fa = va; fb = one; c1.u = M_LAST; end
            J_BACK:  begin
                fa = q; fb = rt ? q : vb; c1.u = M_BACK; c1.q = q.m;
                c1.e = me.e + 18'(q.e);
            end
            default: ;
        endcase
        c1.x = fa.e + fb.e;
        // BACK: how much higher the dividend stands than the product: -1, 0 or 1
        if (now == J_BACK) c1.x = va.e - (rt ? q.e + q.e : q.e);
        if (now == J_BACK && easy && rt) c1.x = '0;             // no remainder is looked at
        three = {2'd0, fa.m} + {1'b0, fa.m, 1'b0};
        for (int i = 0; i < 26; i++) begin
            logic [3:0] g;                      // three bits and the one below
            logic [79:0] w;
            w = {3'd0, fb.m, 1'b0};
            g = w[3 * i +: 4];
            dig[i] = {g[3], 3'(g[2:1]) + 3'(g[0])};
            if (g[3]) dig[i] = {1'b1, 3'd4 - 3'(g[2:1]) - 3'(g[0])};
        end
    end
    man_t             m1, a1;
    logic [77:0]      t1;
    logic [25:0][3:0] g1;
    always_ff @(posedge clk) begin m1 <= fa.m; t1 <= three; g1 <= dig; a1 <= ma; end

    // ---- FEXE2: 26 products in a tree of 4-2 compressors; a constant is added for the rounding, for a product below 2 and for one above ----
    typedef logic [152:0] sum_t;
    typedef struct packed {sum_t s, c;} pair_t;
    function automatic pair_t add3(sum_t i, j, k);
        return '{s: i ^ j ^ k, c: ((i & j) | (i & k) | (j & k)) << 1};
    endfunction
    function automatic pair_t add4(sum_t i, j, k, l);
        pair_t h;
        h = add3(i, j, k);
        return add3(h.s, h.c, l);
    endfunction
    pair_t total, low, high;
    always_comb begin
        sum_t  pp [26];
        sum_t  l1 [14];
        sum_t  l2 [8];
        sum_t  l3 [4];
        sum_t  k0, k1, div_;
        pair_t h;
        logic [6:0] z;
        for (int i = 0; i < 26; i++) begin
            logic [78:0] m;
            unique case (g1[i][2:0])
                3'd1:    m = {3'd0, m1};
                3'd2:    m = {2'd0, m1, 1'b0};
                3'd3:    m = {1'b0, t1};
                3'd4:    m = {1'b0, m1, 2'd0};
                default: m = '0;
            endcase
            // Minus: all bits inverted; the one that is missing goes into the free places of the next product. The highest digit is never negative
            pp[i] = (g1[i][3] ? {{74{1'b1}}, ~m} : 153'(m)) << (3 * i);
            if (i > 0) pp[i][3 * i - 3] = g1[i - 1][3];
        end
        for (int i = 0; i < 6; i++) begin h = add4(pp[4 * i], pp[4 * i + 1], pp[4 * i + 2], pp[4 * i + 3]); l1[2 * i] = h.s; l1[2 * i + 1] = h.c; end
        l1[12] = pp[24]; l1[13] = pp[25];
        for (int i = 0; i < 3; i++) begin h = add4(l1[4 * i], l1[4 * i + 1], l1[4 * i + 2], l1[4 * i + 3]); l2[2 * i] = h.s; l2[2 * i + 1] = h.c; end
        l2[6] = l1[12]; l2[7] = l1[13];
        for (int i = 0; i < 2; i++) begin h = add4(l2[4 * i], l2[4 * i + 1], l2[4 * i + 2], l2[4 * i + 3]); l3[2 * i] = h.s; l3[2 * i + 1] = h.c; end
        total = add4(l3[0], l3[1], l3[2], l3[3]);
        // OBE table 2. Below 2 the leading bit is bit 150, else bit 151
        z  = q1.u == M_LAST ? fbits(q1.p) + 7'd1 : fbits(q1.p);
        k0 = 153'd1 << (8'd150 - 8'(z));
        if (q1.u inside {M_D, M_N, M_T, M_DS, M_NS}) k0 = 153'd1 << 74;
        if (q1.u == M_MUL) unique case (cw.rc)
            2'd0: ;
            2'd1: k0 = q1.s ? {2'd0, {151{1'b1}}} >> z : '0;
            2'd2: k0 = q1.s ? '0 : {2'd0, {151{1'b1}}} >> z;
            2'd3: k0 = '0;
        endcase
        k1 = {k0[151:0], q1.u == M_MUL && k0[0]};
        // BACK: product - dividend; the one that is missing goes below the carries
        div_ = {2'd0, a1, 75'd0};
        div_ = q1.x == 3'sd1 ? div_ << 1 : q1.x == -3'sd1 ? div_ >> 1 : div_;
        if (q1.u == M_BACK) k0 = ~div_;
        low  = add3(total.s, total.c, k0);
        high = add3(total.s, total.c, k1);
        if (q1.u == M_BACK) low.c[0] = 1'b1;
    end
    pair_t total2, low2, high2;
    always_ff @(posedge clk) begin total2 <= total; low2 <= low; high2 <= high; end

    // ---- FEXE3: three adders ----
    sum_t p3, l3_, h3;
    always_ff @(posedge clk) begin
        p3  <= total2.s + total2.c;
        l3_ <= low2.s + low2.c;
        h3  <= high2.s + high2.c;
    end
    always_ff @(posedge clk) begin
        q1 <= c1; q2 <= q1; q3 <= q2;
        if (killed(q1.tag, kill)) q2.v <= 1'b0;
        if (killed(q2.tag, kill)) q3.v <= 1'b0;
        if (!rst_n) begin q1.v <= 1'b0; q2.v <= 1'b0; q3.v <= 1'b0; end
    end

    // ---- FEXE4: the right one of the two sums; the bits below the precision go away ----
    logic [151:0] raw;                          // the product with its leading bit at 151
    val_t         v4, r4;
    always_comb begin
        logic         up2, over;
        logic [151:0] sum, keep;
        logic [6:0]   z;
        fraw_t        u;
        fcut_t        k;
        fres_t        r5;
        logic [150:0] rest;
        logic         half, last, guard, less, none, away, inc, dec, cy;
        logic [68:0]  lsb, qq, keep1, tr;
        up2 = p3[151];
        raw = up2 ? p3[151:0] : {p3[150:0], 1'b0};
        sum = up2 ? h3[151:0] : {l3_[150:0], 1'b0};
        over = up2 ? h3[152] : l3_[151];        // rounded up to the next power of two
        z    = q3.u == M_LAST ? fbits(q3.p) + 7'd1 : q3.u == M_MUL ? fbits(q3.p) : 7'd76;
        keep = ~({152{1'b1}} >> z);
        v4.m = sum[151:76] & keep[151:76];
        v4.e = q3.x + 3'(up2);
        if (over) begin v4.m = {1'b1, 75'd0}; v4.e = v4.e + 3'sd1; end
        // comp1, 2 - v, and comp3, (3 - v)/2, of the product before the rounding; v is next to 1
        if (q3.u == M_D) r4 = q3.x + 3'(up2) == 3'sd0 ? '{e: -3'sd1, m: ~raw[150:75]} : '{e: 3'sd0, m: {1'b1, ~raw[151:77]}};
        else             r4 = q3.x + 3'(up2) == 3'sd0 ? '{e: -3'sd1, m: {1'b1, ~raw[150:76]}} : '{e: 3'sd0, m: {2'b10, ~raw[151:78]}};

        rest = raw[150:0] & ~(keep[150:0] | keep[151:1]);
        {guard, less, none, away, inc, dec, cy, lsb, qq, keep1, tr} = '0;
        half = |(raw & ~keep & (keep >> 1));
        last = |(raw & keep & ~(keep << 1));
        if (q3.u == M_MUL) begin
            // ---- The sum is right but for a tie, which went up and may have to be even ----
            k.pe = half || rest != '0;
            k.up = cw.rc == 2'd0 ? half && (rest != '0 || last) : k.pe && ((cw.rc == 2'd1 && q3.s) || (cw.rc == 2'd2 && !q3.s));
            k.m  = v4.m[75:8];
            k.c  = over;
            if (cw.rc == 2'd0 && half && rest == '0 && !last) begin k.m = raw[151:84] & keep[151:84]; k.c = 1'b0; end
            u = '{s: q3.s, e: q3.e + 18'(up2), m: raw[151:84], g: raw[83], t: raw[82:0] != '0};
        end else begin
            // ---- Quotient or root: q - 1, q or q + 1 by the guard bit and the remainder (OBE table 3), here product - dividend ----
            lsb   = 69'd1 << (7'd69 - fbits(q3.p));
            qq    = q3.q[75:7];
            guard = |(qq & (lsb >> 1));
            last  = |(qq & lsb);
            none  = l3_ == '0;
            less  = !l3_[152] && !none;                         // the quotient is too large
            away  = (cw.rc == 2'd1 && q3.s) || (cw.rc == 2'd2 && !q3.s);
            inc   = away ? guard || (!none && !less) : cw.rc == 2'd0 && guard && (none ? last : !less);
            dec   = !guard && less && !away && cw.rc != 2'd0;
            k.pe  = guard || !none;
            k.up  = inc || (!guard && less && !dec);            // more than the true value
            keep1 = ~(lsb - 69'd1);
            u = '{s: q3.s, e: q3.e, m: qq[68:1], g: qq[0], t: !none};
            {cy, tr} = {1'b0, qq & keep1} + (inc ? {1'b0, lsb} : '0);
            k.m = cy ? {1'b1, 67'd0} : tr[68:1];
            k.c = cy;
            if (less) begin
                // Below a power of two the numbers have one more bit
                if (qq[67:0] == '0) begin
                    u.e = q3.e - 18'd1;
                    {u.m, u.g} = keep1;
                    k.c = !dec;
                    k.m = dec ? keep1[68:1] : {1'b1, 67'd0};
                end else begin
                    {u.m, u.g} = qq - (lsb >> 1);
                    if (dec) k.m = 68'(((qq & keep1) - lsb) >> 1);
                end
            end
        end
        r5  = frange(u, k, q3.p, cw.rc, cw.m[3], cw.m[4], 1'b0);
        out = '{v: q3.v && q3.u inside {M_MUL, M_BACK} && !killed(q3.tag, kill), own: 1'b0, dv: q3.dv, tag: q3.tag, d: q3.d, r: r5.r, s: fst_of(r5, cw.m, q3.de)};
        if (q3.hit || q3.st.drop) begin out.r = q3.r; out.s = q3.st; end
    end
    always_ff @(posedge clk) begin
        if (q3.u == M_D || q3.u == M_DS) d <= v4;
        if (q3.u == M_N || q3.u == M_NS) n <= v4;
        if (q3.u == M_D || q3.u == M_NS) r <= r4;
        if (q3.u == M_T) t <= v4;
        if (q3.u == M_LAST) q <= v4;
    end
endmodule
