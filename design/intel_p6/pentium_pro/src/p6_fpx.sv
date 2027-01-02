// x87 execution unit of port 0: arithmetic, compare and format conversion with
// the latencies of OPT table 2-1. The arithmetic functions are those of the
// Pentium's unit (design/intel_pentium/p5/src/p5_fpu_pkg.sv), which follow
// Intel 241430 chapters 6 and 7.
//
//   add, subtract, compare, conversions   3 clocks, one can start per clock
//   multiply                              5 clocks, one every other clock
//   divide                                17, 36 or 56 clocks by precision
//   square root                           70 clocks, not pipelined
//
// Sample UM and OM with the operands. The ROB decides whether to
// commit the result and records status for the deferred exception.
//
// Some bits of intermediate records are not used
/* verilator lint_off UNUSEDSIGNAL */
module p6_fpx
    import p5_fpu_pkg::*, p6_pkg::*;
(
    input  logic          clk, rst_n,
    input  logic          v,
    input  logic [4:0]    op,                    // FX_*
    input  logic [79:0]   a, b,                  // b: second operand; a holds a memory operand
    input  logic          ea, eb,                // that stack register is empty
    input  logic          full,                  // the push finds no room
    input  logic [1:0]    pc, rc,                // FCW precision (0, 2, 3) and rounding
    input  logic [1:0]    range_mask,            // {UM, OM} from FCW[4:3]
    input  logic [5:0]    tag,
    output logic          ready,                 // takes this operation now
    output logic          done,
    output logic [5:0]    done_tag,
    output logic [79:0]   d,
    output logic [5:0]    exc,                   // {PE, UE, OE, ZE, DE, IE}
    output logic          sf,                    // stack fault
    output logic          c1,                    // rounded up, or stack overflow
    output logic [2:0]    cc,                    // compare: {C3, C2, C0}
    input  logic [63:0]   killed,                // by tag: cancelled
    output logic          busy
);
    // Operations (p6_pkg). Compare: a with b. Loads take the memory format in
    // `a`, stores give it in `d`
    logic [1:0] p;                               // precision as the package counts
    assign p = pc == 0 ? 2'd0 : pc == 2 ? 2'd1 : 2'd2;

    typedef struct packed {
        logic [5:0] exc;
        logic       sf, c1;
        logic [2:0] cc;
    } st_t;
    // What the second stage does
    typedef enum logic [1:0] {M_DONE, M_SUM, M_MUL} mode_t;
    typedef struct packed {
        logic        v;
        logic [5:0]  tag;
        mode_t       m;
        logic        mul;
        logic [79:0] x, y;                       // factors, or x the finished result
        align_t      al;
        logic [1:0]  p, rc, mask;
        st_t         s;
    } s1_t;
    typedef struct packed {
        logic        v;
        logic [5:0]  tag;
        logic        rnd, mul;                   // round u, or x is finished
        u_t          u;
        logic [79:0] x;
        logic [1:0]  p, rc, mask;
        st_t         s;
    } s2_t;
    typedef struct packed {
        logic        v;
        logic [5:0]  tag;
        logic [79:0] d;
        st_t         s;
    } res_t;
    s1_t s1, n1;
    s2_t s2;
    res_t s3, m4, m5, m6, dres;                  // m4 to m6: the further clocks of a product


    typedef enum logic [1:0] {I_IDLE, I_RUN, I_WAIT, I_BCD} it_t;
    it_t         is;                             // divider and square root
    // ------------------------------------------------------------------
    // A short operation must not meet a product on the way out
    assign ready = !(s1.v && s1.mul) || (op != FX_MUL && op != FX_DIV && op != FX_SQRT) ?
                   ((op != FX_DIV && op != FX_SQRT && op != FX_BST) || is == I_IDLE) && !(op != FX_MUL && s2.v && s2.mul) : 1'b0;
    logic go;                                    // an operation starts
    assign go = v && ready;

    assign busy = s1.v || s2.v || s3.v || m4.v || m5.v || m6.v || is != I_IDLE;

    // ------------------------------------------------------------------
    // Stage 1: stack faults, invalid operands, special results, alignment
    logic start_div, start_sqrt;
    logic [79:0] bcd_value;
    assign bcd_value = from_bcd({b[15:0], a[63:0]});
    function automatic logic den(input logic [79:0] x);
        return x[78:64] == 0 && x[63:0] != 0;
    endfunction
    always_comb begin
        logic nan, ie, de, ze, bad, two;
        logic [79:0] y, r, sub_b;
        logic [63:0] ind;
        logic [64:0] i64;
        logic [15:0] w;
        logic [79:0] val;
        logic snan_in, den_in;
        logic dbl;
        logic [63:0] m;
        logic [63:0] magnitude;
        logic over;
        rmem_t rm;
        w = 0; val = 0; snan_in = 0; den_in = 0; dbl = 0; m = 0; magnitude = 0; over = 0;
        n1 = '0; n1.v = go; n1.tag = tag; n1.mul = op == FX_MUL; n1.p = p; n1.rc = rc; n1.mask = range_mask; n1.m = M_DONE; n1.x = a; n1.y = b;
        start_div = 0; start_sqrt = 0;
        two = op == FX_ADD || op == FX_SUB || op == FX_MUL || op == FX_DIV || op == FX_COM || op == FX_UCOM || op == FX_COMI || op == FX_UCOMI;
        y = two ? b : a;
        nan = is_nan(a) || (two && is_nan(y));
        bad = bad_enc(a) || (two && bad_enc(y));
        ie = 0; de = 0; ze = 0; r = X_NAN; sub_b = '0;
        r = rndint(a, rc); i64 = to_i64(r, RZ); ind = 0;
        rm = roundmem(a, op == FX_ST64, rc, range_mask[1], range_mask[0]);
        case (op)
            FX_ADD, FX_SUB, FX_MUL, FX_DIV, FX_SQRT, FX_RND: begin
                if (ea || (two && eb)) begin ie = 1; n1.s.sf = 1; n1.x = X_NAN; end
                else if (bad) begin ie = 1; n1.x = X_NAN; end
                else if (nan) begin
                    ie = is_snan(a) || (two && is_snan(y));
                    n1.x = two && is_nan(a) && is_nan(y) ? pnan(a, y) : is_nan(a) ? pnan(a, a) : pnan(y, y);
                end else begin
                    de = den(a) || (two && den(y));
                    case (op)
                        FX_ADD, FX_SUB: begin
                            sub_b = {b[79] ^ (op == FX_SUB), b[78:0]};
                            if (is_inf(a) && is_inf(sub_b) && a[79] != sub_b[79]) begin ie = 1; n1.x = X_NAN; end
                            else if (is_inf(a)) n1.x = a;
                            else if (is_inf(sub_b)) n1.x = sub_b;
                            else if (is_zero(a) && is_zero(sub_b)) n1.x = {a[79] == sub_b[79] ? a[79] : rc == RD, 79'b0};
                            else begin n1.m = M_SUM; n1.al = ualign(a, sub_b); end
                        end
                        FX_MUL: begin
                            if ((is_inf(a) && is_zero(b)) || (is_zero(a) && is_inf(b))) begin ie = 1; n1.x = X_NAN; end
                            else if (is_inf(a) || is_inf(b)) n1.x = {a[79] ^ b[79], X_INF};
                            else if (is_zero(a) || is_zero(b)) n1.x = {a[79] ^ b[79], 79'b0};
                            else n1.m = M_MUL;
                        end
                        FX_DIV: begin
                            if ((is_inf(a) && is_inf(b)) || (is_zero(a) && is_zero(b))) begin ie = 1; n1.x = X_NAN; end
                            else if (is_inf(a)) n1.x = {a[79] ^ b[79], X_INF};
                            else if (is_zero(b)) begin ze = 1; n1.x = {a[79] ^ b[79], X_INF}; end
                            else if (is_inf(b) || is_zero(a)) n1.x = {a[79] ^ b[79], 79'b0};
                            else start_div = go;
                        end
                        FX_SQRT: begin
                            if (is_zero(a) || (is_inf(a) && !a[79])) n1.x = a;
                            else if (a[79]) begin ie = 1; n1.x = X_NAN; end
                            else start_sqrt = go;
                        end
                        default: begin                                       // FRNDINT
                            n1.x = r;
                            n1.s.exc[5] = r != a && !is_inf(a);
                            n1.s.c1 = r[78:0] > a[78:0];
                        end
                    endcase
                end
            end
            FX_COM, FX_UCOM, FX_COMI, FX_UCOMI: begin
                n1.s.cc = 3'b111;
                if (ea || eb) begin ie = 1; n1.s.sf = 1; end
                else if (bad) ie = 1;
                else if (nan) ie = op == FX_COM || op == FX_COMI || is_snan(a) || is_snan(b);
                else begin
                    de = den(a) || den(b);
                    w = ucmp(a, b);
                    n1.s.cc = {w[14], w[10], w[8]};
                end
            end
            FX_XAM: begin                        // the class of the operand; C1 its sign
                n1.s.c1 = a[79];
                if (ea) n1.s.cc = 3'b101;
                else if (bad_enc(a)) n1.s.cc = 3'b000;
                else if (a[78:64] == 15'h7fff) n1.s.cc = is_nan(a) ? 3'b001 : 3'b011;
                else if (a[78:64] == 0) n1.s.cc = a[63:0] == 0 ? 3'b100 : 3'b110;
                else n1.s.cc = 3'b010;
            end
            FX_LD32, FX_LD64, FX_ILD, FX_LD80, FX_BLD: begin
                case (op)
                    FX_LD32: val = from_f32(a[31:0]);
                    FX_LD64: val = from_f64(a[63:0]);
                    FX_BLD: val = bcd_value;
                    FX_ILD: val = from_i64(a[63:0]);
                    default: val = a;
                endcase
                snan_in = op == FX_LD32 ? a[30:23] == 8'hff && a[22:0] != 0 && !a[22] : op == FX_LD64 && a[62:52] == 11'h7ff && a[51:0] != 0 && !a[51];
                den_in = op == FX_LD32 ? a[30:23] == 0 && a[22:0] != 0 : op == FX_LD64 && a[62:52] == 0 && a[51:0] != 0;
                if (full) begin ie = 1; n1.s.sf = 1; n1.s.c1 = 1; n1.x = X_NAN; end
                else begin
                    ie = snan_in; de = den_in;
                    n1.x = val;
                    if (snan_in) n1.x[62] = 1;
                end
            end
            FX_CHS, FX_ABS: begin
                n1.x = {op == FX_ABS ? 1'b0 : !a[79], a[78:0]};
                if (ea) begin ie = 1; n1.s.sf = 1; n1.x = X_NAN; end
            end
            FX_ST80: begin
                n1.x = a;
                if (ea) begin ie = 1; n1.s.sf = 1; n1.x = X_NAN; end
            end
            FX_ST32, FX_ST64: begin
                dbl = op == FX_ST64;
                m = dbl ? 64'hfff8000000000000 : 64'hffc00000;           // the indefinite value
                if (ea) begin ie = 1; n1.s.sf = 1; end
                else if (bad_enc(a)) ie = 1;
                else if (is_nan(a)) begin
                    ie = is_snan(a);
                    m = dbl ? {a[79], 12'hfff, a[61:11]} : {32'b0, a[79], 9'h1ff, a[61:40]};
                end else if (is_inf(a)) m = dbl ? {a[79], 11'h7ff, 52'b0} : {32'b0, a[79], 8'hff, 23'b0};
                else begin
                    m = rm.v;
                    n1.s.exc[5:3] = {rm.pe, rm.ue, rm.oe};
                    n1.s.c1 = rm.up;
                end
                n1.x = {16'b0, m};
            end
            FX_BST: begin
                magnitude = i64[63] ? -i64[63:0] : i64[63:0];
                ie = ea || bad_enc(a) || a[78:64] == 15'h7fff || i64[64] ||
                     magnitude >= 64'd1000000000000000000;
                n1.s.sf = ea;
                n1.s.exc[5] = !ie && r != a;
                n1.s.c1 = !ie && r[78:0] > a[78:0];
                n1.x = {a[79], 15'b0, magnitude};
            end
            default: begin                                                   // FIST, FISTP
                over = (op == FX_IST32 && i64[63:31] != 0 && i64[63:31] != 33'h1ffffffff) ||
                       (op == FX_IST16 && i64[63:15] != 0 && i64[63:15] != 49'h1ffffffffffff);
                if (ea) begin ie = 1; n1.s.sf = 1; end
                else if (bad_enc(a) || a[78:64] == 15'h7fff || i64[64] || over) ie = 1;
                else begin
                    n1.s.exc[5] = r != a;
                    n1.s.c1 = r[78:0] > a[78:0];
                end
                ind = op == FX_IST32 ? 64'h80000000 : op == FX_IST64 ? 64'h8000000000000000 : 64'h8000;
                n1.x = {16'b0, ie ? ind : i64[63:0]};
            end
        endcase
        // Invalid and zero-divide come before a denormal operand
        if (ie || ze) de = 0;
        n1.s.exc[2:0] = {ze, de, ie};
        if (start_div || start_sqrt || op == FX_BST) n1.v = 0;
    end

    // ------------------------------------------------------------------
    // Stages 2 and 3
    r80_t r3, rd;
    assign r3 = round80(s2.u, s2.p, s2.rc, s2.mask[1], s2.mask[0]);
    always_ff @(posedge clk) begin
        s1 <= n1;
        s2.v <= s1.v; s2.tag <= s1.tag; s2.mul <= s1.mul; s2.x <= s1.x; s2.p <= s1.p; s2.rc <= s1.rc; s2.mask <= s1.mask; s2.s <= s1.s;
        s2.rnd <= s1.m != M_DONE;
        s2.u <= s1.m == M_MUL ? umul(s1.x, s1.y) : usum(s1.al, s1.rc);
        s3.v <= s2.v && !s2.mul; m4.v <= s2.v && s2.mul;
        begin
            res_t t;
            t.v = s2.v; t.tag = s2.tag; t.d = s2.x; t.s = s2.s;
            if (s2.rnd) begin t.d = r3.v; t.s.exc[5:3] = {r3.pe, r3.ue, r3.oe}; t.s.c1 = r3.up; end
            s3.tag <= t.tag; s3.d <= t.d; s3.s <= t.s;
            m4.tag <= t.tag; m4.d <= t.d; m4.s <= t.s;
        end
        m5 <= m4; m6 <= m5;
        if (killed[s1.tag]) s2.v <= 0;
        if (killed[s2.tag]) begin s3.v <= 0; m4.v <= 0; end
        if (killed[m4.tag]) m5.v <= 0;
        if (killed[m5.tag]) m6.v <= 0;
        if (!rst_n) begin s1.v <= 0; s2.v <= 0; s3.v <= 0; m4.v <= 0; m5.v <= 0; m6.v <= 0; end
    end

    // ------------------------------------------------------------------
    // Divide (restoring, two quotient bits per clock) and square root (one bit)
    logic        sq;
    // Shift/add-3 conversion shares the iterative result port. Eighteen
    // packed digits fit in sixty binary bits. Keep the sign of rounded zero.
    logic [59:0] binary_mag;
    logic [71:0] digits;
    logic bcd, bcd_sign;
    st_t bcd_status;
    logic [6:0]  left, age;                      // iterations to go; clocks since the start
    logic [5:0]  itag;
    logic [1:0]  ip, irc, imask;
    logic        isign, ide;
    logic signed [31:0] iexp;
    logic [64:0] dr, quo;
    logic [63:0] dvs, feed;
    logic [127:0] sq_a;
    logic [65:0] sq_r;
    logic [64:0] sq_q;
    u_t          iu;
    assign rd = round80(iu, ip, irc, imask[1], imask[0]);
    logic [6:0]  total;                          // latency of this operation
    assign total = bcd ? 7'd61 : sq ? 7'd70 : ip == 0 ? 7'd17 : ip == 1 ? 7'd36 : 7'd56;
    logic give;                                  // the result leaves; the pipeline goes first
    assign give = is == I_WAIT && age >= total && !s3.v && !m6.v;

    always_ff @(posedge clk) begin
        age <= age + 7'd1;
        case (is)
            I_IDLE: if (go && op == FX_BST) begin
                bcd <= 1; bcd_sign <= n1.x[79]; bcd_status <= n1.s;
                binary_mag <= n1.x[59:0]; digits <= 0;
                itag <= tag; age <= 1; left <= 60; is <= I_BCD;
            end else if (start_div || start_sqrt) begin
                u_t x, y;
                x = u80(a); y = u80(b);
                bcd <= 0; sq <= start_sqrt; itag <= tag; ip <= p; irc <= rc; imask <= range_mask; age <= 7'd1; is <= I_RUN; ide <= den(a) || (start_div && den(b));
                if (start_div) begin
                    logic lt;
                    lt = x.m[127:64] < y.m[127:64];
                    dr <= {1'b0, lt ? x.m[127:64] : {1'b0, x.m[127:65]}};
                    feed <= {!lt && x.m[64], 63'b0};
                    dvs <= y.m[127:64]; quo <= 0;
                    iexp <= x.e - y.e + (lt ? 32'sh3ffe : 32'sh3fff);
                    isign <= x.s ^ y.s;
                    left <= p == 2 ? 7'd33 : p == 1 ? 7'd27 : 7'd13;
                end else begin
                    logic [127:0] rad;
                    rad = {x.m[127:64], 64'b0} >> x.e[0];
                    iexp <= ((x.e - 32'sh3fff) >>> 1) + 32'sh3fff;
                    isign <= 0;
                    sq_a <= rad << 2; sq_r <= {64'b0, rad[127:126]} - 66'd1; sq_q <= 65'd1;
                    left <= 7'd64;
                end
            end
            I_RUN: begin
                logic [127:0] q;
                left <= left - 7'd1;
                if (!sq) begin
                    logic [64:0] r2;
                    logic [1:0] qb;
                    r2 = {dr[63:0], feed[63]};
                    qb[1] = r2 >= {1'b0, dvs};
                    if (qb[1]) r2 = r2 - {1'b0, dvs};
                    r2 = {r2[63:0], feed[62]};
                    qb[0] = r2 >= {1'b0, dvs};
                    if (qb[0]) r2 = r2 - {1'b0, dvs};
                    dr <= r2; feed <= {feed[61:0], 2'b0}; quo <= {quo[62:0], qb};
                    q = ip == 0 ? {quo[23:0], qb, 102'b0} : ip == 1 ? {quo[51:0], qb, 74'b0} : {quo[63:0], qb, 62'b0};
                    q[0] = r2 != 0;
                end else begin
                    logic [67:0] r2, t2;
                    logic qb;
                    r2 = {sq_r, sq_a[127:126]};
                    t2 = {1'b0, sq_q, 2'b01};
                    qb = r2 >= t2;
                    if (qb) r2 = r2 - t2;
                    sq_r <= r2[65:0]; sq_q <= {sq_q[63:0], qb}; sq_a <= sq_a << 2;
                    q = {sq_q[63:0], qb, 62'b0, r2 != 0};
                end
                if (left == 1) begin iu <= '{s: isign, e: iexp, m: q}; is <= I_WAIT; end
            end
            I_BCD: begin
                logic [71:0] adjusted;
                adjusted = digits;
                for (int k = 0; k < 18; k++)
                    if (digits[k*4 +: 4] >= 5) adjusted[k*4 +: 4] = digits[k*4 +: 4] + 4'd3;
                digits <= {adjusted[70:0], binary_mag[59]};
                binary_mag <= binary_mag << 1;
                left <= left - 1;
                if (left == 1) is <= I_WAIT;
            end
            I_WAIT: if (give) is <= I_IDLE;
            default: is <= I_IDLE;
        endcase
        if (!rst_n || (is != I_IDLE && killed[itag])) is <= I_IDLE;    // `v` is never a cancelled one
    end


    always_comb begin
        dres = '0; dres.v = give; dres.tag = itag; dres.d = rd.v; dres.s.exc = {rd.pe, rd.ue, rd.oe, 1'b0, ide, 1'b0}; dres.s.c1 = rd.up;
        if (bcd) begin
            dres.s = bcd_status;
            dres.d = bcd_status.exc[0] ? 80'hffffc000000000000000 : {bcd_sign, 7'b0, digits};
        end
        done = s3.v || m6.v || give;
        {done_tag, d, exc, sf, c1, cc} = s3.v ? {s3.tag, s3.d, s3.s} : m6.v ? {m6.tag, m6.d, m6.s} : {dres.tag, dres.d, dres.s};
    end
endmodule
/* verilator lint_on UNUSEDSIGNAL */
