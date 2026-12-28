// The floating-point unit of the K6. It has registers and a commit unit of its own (US 6,195,744).
// The scheduler gives it x87 operations in order and counts them as complete at once.
//
// An operation enters a window of eight entries. It is computed when those before it are, and
// writes the registers in its last clock; its entry keeps what was there. If the scheduler cancels
// operations, those that have been computed are taken back one by one, the youngest first.
//
// The first clock of an operation reads the registers and adds, multiplies or decides that there is
// nothing to compute, the second one rounds and writes. Division, square root and remainder have a unit
// that takes many clocks; the transcendental functions are programs (k6_fprog) for the same units.
module k6_fpu
    import k6_pkg::*;
(
    input  logic              clk, rst_n,
    // An operation from the scheduler
    input  logic              in_v,
    input  logic [37:0]       in_op,
    input  logic [63:0]       in_data,
    input  logic [31:0]       in_ip,             // address of the instruction
    input  logic [10:0]       in_fop,            // its opcode
    output logic              ready,
    // Addresses of loads, in order
    input  logic              la_v,
    input  logic [31:0]       la,
    input  logic [15:0]       la_sel,
    // Data for stores
    output logic              sd_v, sd_none,     // none: an unmasked exception, nothing is stored
    output logic [63:0]       sd,
    input  logic              sd_pop,
    input  logic [31:0]       sa,
    input  logic [15:0]       sa_sel,
    // Commitment
    input  logic [2:0]        commit_n,          // so many are complete
    input  logic              kill,              // the others are cancelled
    input  logic [15:0]       cs,
    // State
    output logic              busy,              // something has not been computed
    output logic              idle,              // or is not complete
    output logic              es, unmasked,
    output logic [15:0]       sw, cw,
    // Access for microcode, while idle
    input  logic [2:0]        sr_num,
    input  logic              sr_we,
    input  logic [31:0]       sr_wdata,
    output logic [31:0]       sr_rdata,
    // MMX: its registers are the low 64 bits of these, by physical number. It writes them
    // when its instructions are complete; no x87 operation is under way then (k6_core)
    output logic [7:0][63:0]  mm_rf,
    input  logic [3:0]        mm_we,             // in program order, the last write wins
    input  logic [3:0][2:0]   mm_wa,
    input  logic [3:0][63:0]  mm_wd,
    input  logic              mm_touch           // TOS 0, all tags valid
);
    // ---- Registers ----
    logic [7:0][79:0] rf;
    logic [7:0]       emp;                       // empty; both by physical number
    typedef struct packed {
        logic [2:0] top;
        logic       c3, c2, c1, c0;
        logic [6:0] fl;                          // SF PE UE OE ZE DE IE
        logic [7:0] emp;
        logic [12:0] cw;
    } st_t;
    st_t st;
    logic [31:0] fip, fdp;
    logic [15:0] fcs, fds;
    logic [10:0] fop;
    always_comb
        for (int i = 0; i < 8; i++) mm_rf[i] = rf[i][63:0];
    assign emp = st.emp;
    assign cw  = {3'd0, st.cw[12:6], st.cw[5:0]} | 16'h0040;
    assign es  = (st.fl[5:0] & ~st.cw[5:0]) != 6'd0;
    assign unmasked = st.cw[5:0] != 6'h3f;
    assign sw  = {es, st.c3, st.top, st.c2, st.c1, st.c0, es, st.fl};

    // ---- Window ----
    typedef struct packed {
        logic [37:0] op;
        logic [63:0] data;
        logic [31:0] ip, dp;
        logic [10:0] fop;
        logic [15:0] ds;
    } win_t;
    typedef struct packed {                      // what an operation has overwritten
        st_t         st;
        logic        we, xch;
        logic [2:0]  i, j;
        logic [79:0] x;
    } undo_t;
    win_t [7:0]  win;
    undo_t [7:0] und;
    logic [3:0]  in, cmp, rtd;                   // next to enter, to be computed, to be complete
    logic [3:0]  rtd_n, used, waits, open;
    logic        undoing, committed, late_ok, stop;
    assign rtd_n     = rtd + 4'(commit_n);
    assign waits     = in - cmp;
    assign open      = in - rtd;
    assign used      = waits > open ? waits : open;
    assign ready     = !used[3] && !undoing;
    assign committed = waits > in - rtd_n;       // the one that is computed
    assign late_ok   = waits > open;
    assign stop      = kill && !committed;
    assign busy      = cmp != in || undoing;
    assign idle      = !busy && rtd == in;

    // Addresses of loads that have been issued
    logic [15:0][47:0] laq;
    logic [3:0]        laq_in, laq_out;
    logic              takes;
    assign takes = in_v && in_op[36] == 1'b0 && in_op[20];
    always_ff @(posedge clk) begin
        if (la_v) laq[laq_in] <= {la_sel, la};
        laq_in  <= laq_in + 4'(la_v);
        laq_out <= laq_out + 4'(takes);
        if (!rst_n || kill) {laq_in, laq_out} <= '0;
    end

    // ---- The operation that is computed, clock 1 ----
    typedef enum logic [2:0] {F_RUN, F_NORM, F_DIV, F_RND, F_PRG, F_BLD, F_BST} state_t;
    state_t      state;
    win_t        w;
    fd_t         d;
    fu_t         ra, rb, la_n, lb_n, a, b;
    logic        normed, go, full, needs, raw;
    logic [79:0] ta;
    logic [2:0]  sd_n;                           // entries in the queue of store data
    logic [63:0] tmp;
    assign w    = win[cmp[2:0]];
    assign d    = fp_decode(w.op);
    assign ta   = rf[st.top];
    assign ra   = unpack(ta, emp[st.top]);
    assign rb   = d.o == FO_TST ? unpack('0, 1'b0) :
        d.mem ? (d.o == FO_MOV ? unpack({w.data[15:0], tmp}, 1'b0) : unpack_mem({16'd0, w.data}, d.f)) :
        unpack(rf[st.top + d.i], emp[st.top + d.i]);
    assign a    = normed ? la_n : ra;
    assign b    = normed ? lb_n : rb;
    assign full = !emp[st.top - 3'd1];
    assign go   = state == F_RUN && cmp != in && !undoing && (sd_n <= 3'd2) &&
        (!(d.late || (d.o == FO_XCH && (ra.empty || rb.empty))) || late_ok);

    function automatic fu_t normalize(fu_t u);
        logic [5:0] n;
        n = 6'd0;
        for (int i = 0; i < 64; i++) if (u.n.m[4 + i]) n = 6'(63 - i);
        normalize = u;
        if (u.raw) begin
            normalize.n.m = u.n.m << n;
            normalize.n.e = u.n.e - 18'(n);
        end
    endfunction

    logic        hit, two, half, sneg, ie, de, ze, sf, over, far;
    logic [79:0] sx, sy;
    logic [1:0]  pis;
    k6_fspec spec (.d, .a, .b, .full, .hit, .x(sx), .two, .y(sy), .half, .pis, .neg(sneg), .ie, .de, .ze, .sf, .over, .far);
    // These want a leading one in both operands; the others leave it to the rounding
    assign raw   = (d.a && a.raw) || ((d.b || d.mem) && b.raw);
    assign needs = d.o inside {FO_ADD, FO_SUB, FO_MUL, FO_DIV, FO_COM, FO_UCOM, FO_TST, FO_SQRT, FO_PREM, FO_PREM1, FO_XTRACT,
        FO_SIN, FO_COS, FO_TAN, FO_SINCOS, FO_EXP, FO_ATAN, FO_LOG, FO_LOG1P} && raw && !normed && !hit;
    logic        pre;                            // an unmasked exception prevents the operation
    // (a denormal is loaded nevertheless)
    assign pre   = ({ze, de && d.o != FO_LD, ie} & ~st.cw[2:0]) != 3'd0;

    // ---- Programs ----
    fn_t [7:0]         t;
    logic [7:0]        pc, pc_n;
    logic [34:0]       lin;
    logic [2:0]        cond, fin, lop, ld;
    logic [6:0]        kn;
    logic [87:0]       kq;
    fn_t               kv, pa, pb;
    logic signed [6:0] n, n_n;                   // of the table
    fn_t               n16, pow;
    logic [1:0]        quad;
    logic              swapped, sa_x, sb_x;
    logic [7:0][7:0]   starts;
    logic              prg;                      // state of a program
    k6_fprog prog (.pc, .line(lin), .k(half && state == F_RUN ? (pis == 2'd0 ? 7'd3 : 7'd6 + 7'(pis)) : d.o == FO_CONST ? 7'(d.f) : kn), .c(kq), .starts);
    assign {cond, fin} = {lin[34:32], lin[23:21]};
    assign {ld, lop}   = lin[5:0];
    assign kn = lin[20:14] + (lin[13:10] == 4'd9 || lin[9:6] == 4'd9 ? n : 7'd0);
    assign kv = '{kq[87], kq[86], kq[85:68], kq[67:0]};
    always_comb begin
        n16 = '{n == 7'd0, n[6], 18'sd0, {n[6] ? 5'(-n) : n[4:0], 63'd0}};
        for (int i = 0; i < 4; i++) if (!n16.m[67]) begin
            n16.m = n16.m << 1;
            n16.e = n16.e - 18'sd1;
        end
    end
    function automatic fn_t operand(logic [3:0] s, fn_t [7:0] r, fn_t c, u, v);
        return !s[3] ? r[s[2:0]] : s[1] ? (s[0] ? v : u) : c;
    endfunction
    assign pa = operand(lin[9:6], t, kv, n16, pow);
    assign pb = operand(lin[13:10], t, kv, n16, pow);
    // Exponent and significand of the argument, from sqrt(1/2) to sqrt(2)
    logic               upper;
    logic signed [17:0] ex;
    logic [17:0]        exm;
    fn_t                exf;
    assign upper = t[0].m[67:60] > 8'hb4;
    assign ex    = t[0].e + 18'(upper);
    assign exm   = ex[17] ? -ex : ex;
    always_comb begin
        exf = '{ex == 18'sd0, ex[17], 18'sd17, {exm, 50'd0}};
        for (int i = 0; i < 17; i++) if (!exf.m[67]) begin
            exf.m = exf.m << 1;
            exf.e = exf.e - 18'sd1;
        end
    end

    // ---- Units ----
    fn_t         ua, ub;
    fx_t         add_r, mul_r;
    logic        add_z, mul_z, sub, dstart, dodd, dbusy;
    logic [6:0]  steps, stp;
    logic [71:0] dq;
    logic [72:0] drem;
    logic [67:0] dvs;
    logic signed [17:0] apart;
    logic        root, partial;
    assign ua  = prg ? pa : d.swap ? b.n : a.n;
    assign ub  = prg ? pb : d.swap ? a.n : b.n;
    assign sub = prg ? lop == 3'd2 : d.o == FO_SUB;
    k6_fadd adder (.a(ua), .b(ub), .sub, .rc(prg ? 2'd0 : st.cw[11:10]), .r(add_r), .z(add_z));
    k6_fmul multiplier (.a(ua), .b(ub), .r(mul_r), .z(mul_z));
    logic rem_op, div_op;
    assign rem_op  = prg ? lop == 3'd4 : d.o inside {FO_PREM, FO_PREM1};
    assign div_op  = prg ? lop == 3'd3 : d.o == FO_DIV;
    assign root    = !prg && d.o == FO_SQRT;
    assign apart    = ua.e - ub.e;
    assign partial = apart >= 18'sd64;
    always_comb begin
        steps = 7'd66;
        if (prg) steps = 7'd70;
        else if (st.cw[9:8] == 2'd0) steps = 7'd26;
        else if (st.cw[9:8] == 2'd2) steps = 7'd55;
        dodd = root && ua.e[0];
        if (rem_op) begin
            steps = partial ? 7'd33 + {2'd0, apart[4:0]} : apart < 18'sd0 ? 7'd1 : 7'(apart) + 7'd1;
            dodd  = apart < 18'sd0;
        end
    end
    k6_fdiv divider (.clk, .start(dstart), .root, .a(ua.m), .b(ub.m), .odd(dodd), .steps, .busy(dbusy), .q(dq), .rem(drem));

    // Remainder: to the nearest multiple?
    logic        near, r_up, part;
    logic [73:0] r2;
    logic [72:0] rest;
    logic        ds;                             // sign of the result
    logic signed [17:0] dexp;
    logic        is_rem;
    assign r2   = {drem, 1'b0};
    assign r_up = near && (r2 > {2'd0, dvs, 4'd0} || (r2 == {2'd0, dvs, 4'd0} && dq[0]));
    assign rest = r_up ? {1'b0, dvs, 4'd0} - drem : drem;

    // ---- Clock 2 ----
    typedef struct packed {
        logic        dir;                        // the result is x
        logic [79:0] x, y;
        logic        two, pre;
        logic [6:0]  fl;
        logic        c1;
        logic [2:0]  cc, ccm;                    // C3 C2 C0, and which of them change
    } res_t;
    res_t        q, q_n;
    fx_t         fx, fx_n, shifted;
    logic        low;
    fn_t         r;
    logic        again, tiny, rinf, oe, ue, pe, up;
    logic        intg;                           // to an integer
    logic        ex2;                            // integer of FRNDINT gets its leading one back
    logic        final_l, plain;
    logic [6:0]  prec;
    logic signed [17:0] emin, emax;
    logic [1:0]  rc;
    fd_t         dq2;                            // like d
    assign dq2     = d;
    assign final_l = !prg || fin != 3'd0;
    assign plain   = prg && fin == 3'd0;
    assign intg    = prg ? lop == 3'd5 : d.o inside {FO_RND, FO_IST, FO_BST} && !ex2;
    always_comb begin
        prec = 7'd64;
        emin = -18'sd16382;
        emax = 18'sd16383;
        rc   = st.cw[11:10];
        if (d.o == FO_ST) begin
            prec = d.f[0] ? 7'd53 : 7'd24;
            emin = d.f[0] ? -18'sd1022 : -18'sd126;
            emax = d.f[0] ? 18'sd1023 : 18'sd127;
        end else if (d.o inside {FO_ADD, FO_SUB, FO_MUL, FO_DIV, FO_SQRT})
            prec = st.cw[9:8] == 2'd0 ? 7'd24 : st.cw[9:8] == 2'd2 ? 7'd53 : 7'd64;
        if (plain) begin
            prec = lop == 3'd5 ? 7'd64 : 7'd68;
            rc   = 2'd0;
        end
        if (intg) emin = 18'sd63;
    end
    k6_fround rounder (.a(fx), .low, .p(prec), .rc, .emin, .emax, .free((plain || ex2) && !intg), .om(st.cw[3] || intg), .um(st.cw[4] || intg),
        .again, .shifted, .r, .sub(tiny), .inf(rinf), .oe, .ue, .pe, .up);

    // Result in the formats of registers and memory
    logic [79:0] rx;
    logic [63:0] rm, ival;
    logic        iover;
    always_comb begin
        rx = {fx.s, rinf ? 15'h7fff : tiny ? 15'd0 : 15'(r.e + 18'sd16383), rinf ? {1'b1, 63'd0} : r.m[67:4]};
        if (r.z) rx = {fx.s, 79'd0};
        if (q.dir) rx = q.x;
        // To single and double
        if (q.dir)
            rm = d.f[0] ? {q.x[79], q.x[78:64] == 15'h7fff ? 11'h7ff : 11'd0, q.x[62:11]} :
                {32'd0, q.x[79], q.x[78:64] == 15'h7fff ? 8'hff : 8'd0, q.x[62:40]};
        else begin
            rm = d.f[0] ? {fx.s, rinf ? 11'h7ff : tiny ? 11'd0 : 11'(r.e + 18'sd1023), r.m[66:15]} :
                {32'd0, fx.s, rinf ? 8'hff : tiny ? 8'd0 : 8'(r.e + 18'sd127), r.m[66:44]};
            if (r.z || rinf) rm = d.f[0] ? {fx.s, {11{rinf}}, 52'd0} : {32'd0, fx.s, {8{rinf}}, 23'd0};
        end
        // To integers
        ival  = r.z ? 64'd0 : r.m[67:4];
        iover = q.dir || (d.o == FO_BST ? ival > 64'd999999999999999999 :
            d.f == 3'd2 ? ival > 64'h7fff + 64'(fx.s) : d.f == 3'd3 ? ival > 64'h7fffffff + 64'(fx.s) :
            ival > 64'h7fffffffffffffff + 64'(fx.s));
    end
    assign n_n = lop == 3'd5 ? (fx.s ? -ival[6:0] : ival[6:0]) : n;

    // ---- BCD ----
    logic [63:0] bin;
    logic [71:0] bcd, bcd_a;
    logic [6:0]  cnt;
    logic        bsgn, bbad, bc1;
    logic [6:0]  bfl;                            // flags of the conversion
    always_comb
        for (int i = 0; i < 18; i++) bcd_a[4*i +: 4] = bcd[4*i +: 4] + (bcd[4*i +: 4] > 4'd4 ? 4'd3 : 4'd0);

    // ---- What the first clock passes on ----
    logic        lt, eq;
    logic [2:0]  nx;
    logic signed [17:0] sc;
    logic [17:0] xe;
    function automatic fx_t widen(fn_t v);
        return '{v.s, v.e, {1'b0, v.m, 71'd0}, 1'b0};
    endfunction
    always_comb begin
        logic ma, mg;
        // Compare: magnitudes, then signs
        mg = a.inf ? !b.inf : !b.inf && !a.zero && (b.zero || a.n.e > b.n.e || (a.n.e == b.n.e && a.n.m > b.n.m));
        ma = (a.inf && b.inf) || (a.zero && b.zero) || (!a.inf && !b.inf && !a.zero && !b.zero && a.n.e == b.n.e && a.n.m == b.n.m);
        eq = ma && (a.n.s == b.n.s || a.zero);
        lt = !eq && (a.zero ? !b.n.s : b.zero ? a.n.s : a.n.s != b.n.s ? a.n.s : a.n.s ? mg : !mg);
        q_n     = '0;
        // Everything else has a result that only has to be written
        q_n.dir = hit || !(d.o inside {FO_ADD, FO_SUB, FO_MUL, FO_DIV, FO_LD, FO_CONST, FO_SQRT, FO_RND, FO_SCALE, FO_PREM, FO_PREM1, FO_XTRACT,
            FO_SIN, FO_COS, FO_TAN, FO_SINCOS, FO_EXP, FO_ATAN, FO_LOG, FO_LOG1P, FO_ST, FO_IST, FO_BST, FO_BLD});
        q_n.x   = sx;
        q_n.y   = sy;
        q_n.two = two && d.o inside {FO_TAN, FO_SINCOS, FO_XTRACT};
        q_n.fl  = {sf, 3'd0, ze, de, ie};
        q_n.c1  = over;
        q_n.pre = pre;
        fx_n    = widen(a.n);
        sc      = b.n.e < 18'sd0 ? 18'sd0 : b.n.e >= 18'sd16 ? 18'sd65535 : 18'(b.n.m[67:51] >> (5'd16 - b.n.e[4:0]));
        xe      = a.n.e[17] ? -a.n.e : a.n.e;
        nx      = 3'd0;
        case (d.o)
            FO_ADD, FO_SUB: begin
                fx_n = add_r;
                if (!hit && add_z) begin
                    q_n.dir = 1'b1;
                    q_n.x   = {add_r.s, 79'd0};
                end
            end
            FO_MUL: fx_n = mul_r;
            FO_LD:  fx_n = widen(b.n);
            FO_SCALE: fx_n.e = b.n.s ? a.n.e - sc : a.n.e + sc;
            FO_CONST: begin
                fx_n = widen(kv);
                if (kv.z && !hit) {q_n.dir, q_n.x} = {1'b1, 80'd0};
            end
            FO_MOV: if (!hit) {q_n.dir, q_n.x} = {1'b1, d.b || d.mem ? b.x : a.x};
            FO_CHS, FO_ABS: if (!hit) {q_n.dir, q_n.x} = {1'b1, d.o == FO_CHS && !ta[79], ta[78:0]};
            FO_XCH: begin
                q_n.dir = 1'b1;
                q_n.x   = ra.empty ? INDEFINITE : ra.x;
                q_n.y   = rb.empty ? INDEFINITE : rb.x;
            end
            FO_COM, FO_UCOM, FO_TST: begin
                q_n.dir = 1'b1;
                q_n.ccm = 3'b111;
                q_n.cc  = hit ? 3'b111 : {eq, 1'b0, lt};
            end
            FO_XAM: begin
                q_n = '0;
                q_n.dir = 1'b1;
                q_n.c1  = ra.x[79];
                q_n.ccm = 3'b111;
                q_n.cc  = ra.empty ? 3'b101 : ra.bad ? 3'b000 : ra.nan ? 3'b001 : ra.inf ? 3'b011 : ra.zero ? 3'b100 : ra.den ? 3'b110 : 3'b010;
            end
            FO_XTRACT: begin
                fx_n = '{a.n.e[17], 18'sd17, {1'b0, xe, 121'd0}, 1'b0};
                if (!hit) begin
                    q_n.two = 1'b1;
                    q_n.y   = {a.n.s, 15'h3fff, a.n.m[67:4]};
                    if (a.n.e == 18'sd0) {q_n.dir, q_n.x} = {1'b1, 80'd0};
                end
            end
            FO_PREM, FO_PREM1: if (hit && !ie && !b.nan && !a.nan) q_n.ccm = 3'b111;
                else if (hit) q_n.ccm = 3'b010;
            FO_SIN, FO_COS, FO_TAN, FO_SINCOS: begin
                q_n.ccm = 3'b010;
                q_n.cc  = {1'b0, far, 1'b0};
                if (!hit) begin
                    q_n.two = d.o inside {FO_TAN, FO_SINCOS};
                    q_n.y   = {1'b0, 15'h3fff, 1'b1, 63'd0};
                end
            end
            FO_ST: ;
            FO_STLO, FO_STHI: if (!hit) q_n.x = ra.x;
            default: ;
        endcase
        if (half && !hit) begin                  // FPATAN with an axis
            fx_n   = widen(kv);
            fx_n.s = sneg;
        end
        if (far) q_n.two = 1'b0;
    end

    // ---- End of an operation ----
    logic        ends;
    logic        w1, w2, bars;
    logic [2:0]  i1, i2;
    logic [79:0] x1, x2;
    st_t         st_n;
    logic [6:0]  fl;
    logic        c1;
    logic        push1, push2;                   // to the queue of store data
    logic [63:0] sdat;
    logic        snone;
    logic        fmem;
    always_comb begin
        logic [2:0] tn;
        logic       two_e;
        fl    = q.fl;
        c1    = q.c1;
        bars  = 1'b0;
        x1    = rx;
        x2    = q.y;
        if (state == F_RND && !q.dir && !q.pre) begin
            bars = d.o == FO_ST && ((oe && !st.cw[3]) || (ue && !st.cw[4]));
            // ASSUMPTION A97: a transcendental function sets PE even if its result is exact, and UE if it is tiny, as the host does
            fl[5:3] = fl[5:3] | {(ex2 ? q.fl[5] : pe || prg) && !bars, (ue || (prg && low)) && !intg && !ex2, oe && !intg && !ex2};
            if (d.o == FO_CONST || d.o == FO_LD) fl[5:3] = 3'd0;
            c1 = ex2 || d.o inside {FO_PREM, FO_PREM1} ? q.c1 : up && !bars && d.o != FO_CONST;
        end
        if (d.o inside {FO_IST, FO_BST} && iover && !q.pre) begin
            fl = {q.fl[6], 6'd1};
            c1 = q.c1;
        end
        two_e = q.two;
        st_n  = st;
        if (state == F_BST) fl = bfl;
        if (state == F_BST) c1 = bc1;
        st_n.fl = st.fl | fl;
        if (!d.keep) st_n.c1 = c1;
        if (q.ccm[2]) st_n.c3 = q.cc[2];
        if (q.ccm[1]) st_n.c2 = q.cc[1];
        if (q.ccm[0]) st_n.c0 = q.cc[0];
        fmem  = ((fl[2:0] & ~st.cw[2:0] & {1'b1, d.o != FO_LD, 1'b1}) != 3'd0) || bars;     // nothing else changes
        w1 = 1'b0;
        w2 = 1'b0;
        tn = d.push ? st.top - 3'd1 : st.top;
        i1 = d.push ? tn : st.top + d.d;
        i2 = d.o == FO_XCH ? st.top : st.top - 3'd1;
        if (d.o == FO_XCH) x1 = q.x;
        if (!fmem) begin
            w1 = d.w;
            w2 = two_e || d.o == FO_XCH;
            if (two_e) tn = st.top - 3'd1;
            if (w1) st_n.emp[i1] = 1'b0;
            if (w2) st_n.emp[i2] = 1'b0;
            if (d.pop != 2'd0) st_n.emp[st.top] = 1'b1;
            if (d.pop == 2'd2) st_n.emp[st.top + 3'd1] = 1'b1;
            st_n.top = tn + 3'(d.pop);
            case (d.o)
                FO_FREE:  st_n.emp[st.top + d.i] = 1'b1;
                FO_DEC:   st_n.top = st.top - 3'd1;
                FO_INC, FO_RAWHI, FO_RAWLD: st_n.top = st.top + 3'd1;
                FO_CLEX:  st_n.fl = 7'd0;
                FO_INIT:  begin
                    st_n     = '0;
                    st_n.emp = '1;
                    st_n.cw  = 13'h033f;
                end
                FO_LDCW:  st_n.cw = w.data[12:0];
                FO_EMMS:  begin
                    st_n.emp = '1;
                    st_n.top = 3'd0;
                end
                default: ;
            endcase
            if (d.o == FO_RAWLD) begin
                i1 = st.top;
                x1 = {w.data[15:0], tmp};
                st_n.emp = st.emp;
            end
        end
        // Data for the store unit
        push1 = 1'b0;
        push2 = 1'b0;
        snone = fmem;
        sdat  = rm;
        case (d.o)
            FO_ST:    push1 = 1'b1;
            FO_IST:   begin
                push1 = 1'b1;
                sdat  = iover ? (d.f == 3'd2 ? 64'h8000 : d.f == 3'd3 ? 64'h80000000 : 64'h8000000000000000) : fx.s ? -ival : ival;
            end
            FO_STLO:  begin
                push1 = 1'b1;
                sdat  = q.x[63:0];
            end
            FO_STHI:  begin
                push1 = 1'b1;
                sdat  = {48'd0, q.x[79:64]};
            end
            FO_RAWLO: begin
                push1 = 1'b1;
                sdat  = ta[63:0];
            end
            FO_RAWHI: begin
                push1 = 1'b1;
                sdat  = {48'd0, ta[79:64]};
            end
            FO_BST:   begin
                {push1, push2} = 2'b11;
                sdat  = bbad ? 64'hc000000000000000 : bcd[63:0];
            end
            default: ;
        endcase
    end
    logic       turn;                            // FRNDINT: once more, for the leading one
    assign turn = state == F_RND && d.o == FO_RND && !q.dir && !q.pre && !ex2 && !(again && !low);
    assign ends = state == F_BST ? cnt == 7'd0 :
        state == F_RND && final_l && !(again && !low && !q.dir && !q.pre) && !turn && d.o != FO_BST && !(prg && fin == 3'd4);

    // ---- Queue of store data ----
    typedef struct packed {
        logic [63:0] x;
        logic        none, first;
        logic [2:0]  i;
    } sd_t;
    sd_t [3:0]  sdq;
    assign sd_v = sd_n != 3'd0;
    assign {sd, sd_none} = {sdq[0].x, sdq[0].none};
    always_ff @(posedge clk) begin
        logic [2:0] at;
        at = sd_n - 3'(sd_pop);
        if (sd_pop) sdq <= {sdq[3], sdq[3:1]};
        if (ends && !stop && push1) begin
            sdq[at[1:0]] <= '{sdat, snone, 1'b1, cmp[2:0]};
            if (push2) sdq[at[1:0] + 2'd1] <= '{bbad ? 64'hffff : {48'd0, bsgn, 7'd0, bcd[71:64]}, snone, 1'b0, cmp[2:0]};
            at = at + 3'd1 + 3'(push2);
        end
        sd_n <= !rst_n || kill ? 3'd0 : at;
    end

    // ---- Control ----
    assign dstart = ((go && !hit && !pre && !needs && (div_op || rem_op || root)) ||
        (state == F_PRG && prg && ((lop == 3'd3) || (lop == 3'd4 && apart >= -18'sd1))));
    logic yes;                                   // the program jumps
    logic signed [17:0] ea_x;
    logic wide_x;
    always_comb begin
        unique case (cond)
            3'd1: yes = 1'b1;
            3'd2: yes = n_n == 7'd0;
            3'd3: yes = quad[0];
            3'd4: yes = swapped;
            3'd5: yes = sa_x;
            3'd6: yes = pow.z;
            3'd7: yes = d.o == FO_SINCOS;
            default: yes = 1'b0;
        endcase
        pc_n = yes ? lin[31:24] : pc + 8'd1;
        // FYL2XP1: beyond sqrt(1/2) and sqrt(2)
        wide_x = a.n.e >= -18'sd1 || (a.n.e == -18'sd2 && a.n.m[67:60] >= (a.n.s ? 8'h95 : 8'hd4));
    end
    logic fsign;
    always_comb
        case (fin)
            3'd2:       fsign = quad[1] ^ sa_x;
            3'd3, 3'd4: fsign = quad[1] ^ quad[0];
            default:    fsign = d.o == FO_TAN ? sa_x ^ quad[0] : d.o == FO_ATAN && sb_x;
        endcase

    always_ff @(posedge clk) begin
        case (state)
            F_RUN: if (go) begin
                q      <= q_n;
                fx     <= fx_n;
                low    <= 1'b0;
                ex2    <= 1'b0;
                state  <= F_RND;
                near   <= d.o == FO_PREM1;
                {sa_x, sb_x} <= {a.n.s, b.n.s};
                // A compare sets its condition codes nevertheless
                if (pre && !(needs && d.o inside {FO_COM, FO_UCOM, FO_TST})) begin
                    q.dir <= 1'b1;
                    if (d.o inside {FO_PREM, FO_PREM1}) {q.ccm, q.cc} <= 6'b010_000;
                end else if (needs) begin
                    state  <= F_NORM;
                    la_n   <= normalize(a);
                    lb_n   <= normalize(b);
                end else if (d.o == FO_BLD && !hit) begin
                    state <= F_BLD;
                    cnt   <= 7'd18;
                    bin   <= 64'd0;
                    bcd   <= {w.data[7:0], tmp};
                    bsgn  <= w.data[15];
                end else if (!hit && !half) begin
                    if (div_op || rem_op || root) begin
                        state  <= F_DIV;
                        ds     <= rem_op ? a.n.s : !root && (a.n.s ^ b.n.s);
                        dexp   <= root ? {ua.e[17], ua.e[17:1]} : rem_op ? (partial ? ua.e - 18'(steps) + 18'sd1 : ub.e) : apart;
                        dvs    <= ub.m;
                        stp    <= steps;
                        is_rem <= rem_op;
                        part   <= partial;
                        if (partial) near <= 1'b0;
                        if (rem_op && apart < -18'sd1) begin
                            state   <= F_RND;
                            {q.dir, q.x} <= {!a.den, a.x};
                            q.ccm   <= 3'b111;
                        end
                    end else if (d.o inside {FO_SIN, FO_COS, FO_TAN, FO_SINCOS, FO_EXP, FO_ATAN, FO_LOG, FO_LOG1P}) begin
                        state   <= F_PRG;
                        prg     <= 1'b1;
                        near    <= 1'b1;
                        t[0]    <= a.n;
                        t[3]    <= b.n;
                        pow.z   <= 1'b1;
                        swapped <= 1'b0;
                        case (d.o)
                            FO_SIN: pc <= starts[0];
                            FO_COS: pc <= starts[1];
                            FO_EXP: pc <= starts[3];
                            FO_LOG: pc <= starts[5];
                            FO_LOG1P: pc <= wide_x ? starts[7] : starts[6];
                            FO_ATAN: begin
                                pc <= starts[4];
                                t[0] <= b.n;
                                t[1] <= a.n;
                                if (b.n.e > a.n.e || (b.n.e == a.n.e && b.n.m > a.n.m)) begin
                                    swapped <= 1'b1;
                                    t[0] <= a.n;
                                    t[1] <= b.n;
                                end
                                t[1].s <= 1'b0;
                            end
                            default: pc <= starts[2];
                        endcase
                        if (d.o inside {FO_SIN, FO_COS, FO_TAN, FO_SINCOS, FO_ATAN}) t[0].s <= 1'b0;
                    end
                end
                normed <= needs && (!pre || d.o inside {FO_COM, FO_UCOM, FO_TST});
            end
            F_NORM: state <= F_RUN;
            F_DIV: if (!dbusy) begin
                state <= F_RND;
                fx    <= '{ds, dexp, 140'(dq) << (8'd139 - 8'(stp)), drem != 73'd0};
                if (is_rem) begin
                    fx <= '{ds ^ r_up, dexp, {rest, 67'd0}, 1'b0};
                    quad <= dq[1:0] + 2'(r_up);
                    if (!prg) begin
                        q.ccm <= 3'b111;
                        q.cc  <= {dq[1] ^ (r_up && dq[0]), 1'b0, dq[2] ^ (r_up && dq[1:0] == 2'd3)};
                        q.c1  <= dq[0] ^ r_up;
                        if (part) {q.cc, q.c1} <= 4'b0100;
                        // Zero, and no underflow, however small the operands are
                        if (rest == 73'd0) {q.dir, q.x} <= {1'b1, ds, 79'd0};
                    end
                end
                if (prg && fin != 3'd0) fx.s <= ds ^ fsign;
            end
            F_PRG: begin
                state <= F_RND;
                low   <= 1'b0;
                fx    <= lop == 3'd0 ? mul_r : add_r;
                if (fin != 3'd0) fx.s <= (lop == 3'd0 ? mul_r.s : add_r.s) ^ fsign;
                case (lop)
                    3'd3: begin
                        state  <= F_DIV;
                        ds     <= pa.s ^ pb.s;
                        dexp   <= apart;
                        stp    <= steps;
                        is_rem <= 1'b0;
                    end
                    3'd4: begin
                        ds     <= pa.s;
                        dexp   <= ub.e;
                        dvs    <= ub.m;
                        stp    <= steps;
                        is_rem <= 1'b1;
                        if (apart >= -18'sd1) state <= F_DIV;
                        else begin
                            quad <= 2'd0;
                            fx   <= widen(pa);
                        end
                    end
                    3'd5: fx <= '{pa.s, pa.e + 18'sd4, {1'b0, pa.m, 71'd0}, 1'b0};
                    3'd6: begin
                        state <= F_PRG;
                        pc    <= pc_n;
                    end
                    3'd7: begin
                        state <= F_PRG;
                        pc    <= pc_n;
                        t[0].e <= upper ? -18'sd1 : 18'sd0;
                        pow   <= exf;
                    end
                    default: ;
                endcase
            end
            F_RND: begin
                if (again && !low && !q.dir && !q.pre) begin
                    fx  <= shifted;
                    low <= 1'b1;
                end else if (turn) begin
                    ex2   <= 1'b1;
                    low   <= 1'b0;
                    q.fl[5] <= pe;
                    q.c1  <= up;
                    fx    <= '{fx.s, 18'sd63, {1'b0, r.m, 71'd0}, 1'b0};
                    if (r.z) {q.dir, q.x} <= {1'b1, fx.s, 79'd0};
                end else if (d.o == FO_BST) begin
                    state <= F_BST;
                    cnt   <= 7'd64;
                    bin   <= ival;
                    bcd   <= 72'd0;
                    bsgn  <= fx.s;
                    bbad  <= iover;
                    bfl   <= fl;
                    bc1   <= c1;
                end else if (prg && !ends) begin
                    state <= F_PRG;
                    pc    <= pc_n;
                    if (fin == 3'd4) q.y <= rx;
                    else if (lop == 3'd5) n <= n_n;
                    else begin
                        t[ld] <= r;
                        t[ld].s <= fx.s;
                    end
                end
            end
            F_BLD: begin
                cnt <= cnt - 7'd1;
                bin <= {bin[60:0], 3'd0} + {bin[62:0], 1'b0} + 64'(bcd[71:68]);
                bcd <= bcd << 4;
                if (cnt == 7'd0) begin
                    bin   <= bin;
                    state <= F_RND;
                    fx    <= '{bsgn, 18'sd63, {1'b0, bin, 75'd0}, 1'b0};
                end
            end
            F_BST: if (cnt != 7'd0) begin
                cnt <= cnt - 7'd1;
                {bcd, bin} <= {bcd_a[70:0], bin, 1'b0};
            end
            default: state <= F_RUN;
        endcase
        if (ends) begin
            state <= F_RUN;
            prg   <= 1'b0;
        end
        if (!rst_n || stop) begin
            state  <= F_RUN;
            prg    <= 1'b0;
            normed <= 1'b0;
        end
    end

    // ---- Registers, window and commitment ----
    undo_t       old;
    logic [3:0]  last;
    assign last = cmp - 4'd1;
    assign old  = und[last[2:0]];
    always_ff @(posedge clk) begin
        if (in_v) win[in[2:0]] <= '{in_op, in_data, in_ip, laq[laq_out][31:0], in_fop, laq[laq_out][47:32]};
        if (sd_pop && sdq[0].first) {win[sdq[0].i].ds, win[sdq[0].i].dp} <= {sa_sel, sa};
        in  <= kill ? rtd_n : in + 4'(in_v);
        rtd <= rtd_n;
        if (ends && !stop) begin
            cmp <= cmp + 4'd1;
            st  <= st_n;
            und[cmp[2:0]] <= '{st, w1, d.o == FO_XCH && w1, i1, i2, rf[i1]};
            if (w1) rf[i1] <= x1;
            if (w2) rf[i2] <= x2;
            if (d.o == FO_XCH && w2) {rf[i1], rf[i2]} <= {q.x, q.y};
            if (d.o == FO_TMP) tmp <= w.data;
        end
        if (kill) undoing <= in - (cmp + 4'(ends && !stop)) < in - rtd_n;
        if (undoing) begin
            if (cmp == in) undoing <= 1'b0;
            else begin
                cmp <= last;
                st  <= old.st;
                if (old.xch) {rf[old.i], rf[old.j]} <= {rf[old.j], rf[old.i]};
                else if (old.we) rf[old.i] <= old.x;
                undoing <= last != in;
            end
        end
        // The pointers are those of the last complete instruction that sets them
        for (int k = 0; k < 4; k++) if (3'(k) < commit_n) begin
            win_t v;
            fd_t  f;
            logic [3:0] at;
            at = rtd + 4'(k);
            v  = win[at[2:0]];
            f  = fp_decode(v.op);
            if (f.ip) {fip, fcs, fop} <= {v.ip, cs, v.fop};
            if (f.dp) begin
                {fdp, fds} <= {v.dp, v.ds};
                if (sd_pop && sdq[0].first && sdq[0].i == at[2:0]) {fdp, fds} <= {sa, sa_sel};
            end
            if (f.o == FO_INIT) {fip, fcs, fop, fdp, fds} <= '0;
        end
        if (sr_we) case (sr_num)
            3'd0: st.cw <= sr_wdata[12:0];
            3'd1: {st.c3, st.top, st.c2, st.c1, st.c0, st.fl} <= {sr_wdata[14:8], sr_wdata[6:0]};
            3'd2: for (int i = 0; i < 8; i++) st.emp[i] <= sr_wdata[2*i +: 2] == 2'b11;
            3'd3: fip <= sr_wdata;
            3'd4: {fop, fcs} <= sr_wdata[26:0];
            3'd5: fdp <= sr_wdata;
            3'd6: fds <= sr_wdata[15:0];
            default: ;
        endcase
        for (int k = 0; k < 4; k++) if (mm_we[k]) rf[mm_wa[k]] <= {16'hffff, mm_wd[k]};
        if (mm_touch) {st.top, st.emp} <= '0;
        if (!rst_n) begin
            {in, cmp, rtd} <= '0;
            undoing <= 1'b0;
            // DS table 26
            rf  <= '0;
            st  <= '0;
            {fip, fcs, fop, fdp, fds} <= '0;
        end
    end
    always_comb
        case (sr_num)
            3'd0: sr_rdata = {16'd0, cw};
            3'd1: sr_rdata = {16'd0, sw};
            3'd2: begin
                sr_rdata = 32'd0;
                for (int i = 0; i < 8; i++)
                    sr_rdata[2*i +: 2] = emp[i] ? 2'b11 : rf[i][78:0] == 79'd0 ? 2'b01 :
                        rf[i][78:64] == 15'd0 || rf[i][78:64] == 15'h7fff || !rf[i][63] ? 2'b10 : 2'b00;
            end
            3'd3: sr_rdata = fip;
            3'd4: sr_rdata = {5'd0, fop, fcs};
            3'd5: sr_rdata = fdp;
            default: sr_rdata = {16'd0, fds};
        endcase
endmodule
