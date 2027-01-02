// FPREM and FPREM1, a part of FMUL: one quotient bit in each clock, then the remainder moves to its place, two bits in each clock.
//
// 9 + e + n clocks (specification 13.5). With exponents that differ by 64 or more only a part is done (A127).
module k7_fprem
    import k7_pkg::*;
(
    input  logic       clk, rst_n,
    input  logic       v,                       // in FEXE1
    input  fx_t        x,
    input  fcw_t       cw,
    input  kill_t      kill,
    // To the scheduler: the result comes as that of a multiplication that is picked now
    output logic       take,
    output tag_t       take_tag,
    output logic       take_dv,
    output preg_t      take_d,
    output logic       busy,
    output fout_t      out
);
    typedef enum logic [2:0] {S_IDLE, S_SUB, S_LAST, S_NORM, S_TAKE, S_WAIT} state_t;
    state_t      state;
    fout_t       o;
    logic        hit, near_, part;
    logic [6:0]  n;
    logic [2:0]  c, quo;
    logic [70:0] r, d;                          // two bits before the point of the divisor, one behind its last one
    logic        s;
    logic [17:0] e;
    fnum_t       a, b;
    logic        mine, start, gone;
    assign mine  = x.fop inside {F_PREM, F_PREM1};
    assign start = v && mine && !killed(x.tag, kill);
    assign gone  = killed(o.tag, kill);
    assign take  = state == S_TAKE && !gone;
    assign {take_tag, take_dv, take_d} = {o.tag, o.dv, o.d};
    assign busy  = (v && mine) || (state != S_IDLE && !(state == S_WAIT && c[2]));

    fst_t        s0;
    freg_t       r0;
    logic        h0, stay;                      // the dividend is the remainder
    logic signed [18:0] far;
    always_comb begin
        logic ie, nan;
        a   = fnum(x.a);
        b   = fnum(x.b);
        far = signed'({1'b0, a.e}) - signed'({1'b0, b.e});
        ie  = x.su || a.bad || b.bad;
        nan = a.nan || b.nan;
        h0  = 1'b1;
        r0  = FINDEF;
        if (ie) ;
        else if (nan) begin r0 = nan_of(a, b, 1'b1, 1'b1); ie = a.snan || b.snan; end
        else if (a.inf || b.zero) ie = 1'b1;
        else if (a.zero) r0 = fzero(a.s);
        else h0 = 1'b0;
        stay = !h0 && far < (x.fop == F_PREM1 ? -19'sd1 : 19'sd0);
        if (!h0 && b.inf) begin h0 = 1'b1; r0 = x.a; r0.k = K_NUM; end
        s0  = fst_pre(x.su, 1'b0, 1'b0, !ie && !nan && (a.den || b.den), ie, cw.m);
        s0.ccm = ie || nan || s0.drop ? 3'b010 : 3'b111;
    end

    // ---- End: a small remainder is exact, but not masked it is moved as every other result ----
    fst_t  se;
    freg_t re;
    always_comb begin
        fres_t f;
        f  = fround('{s: s, e: e, m: r[69:2], g: 1'b0, t: 1'b0}, 2'd3, 2'd0, 1'b1, cw.m[4], 1'b1);
        re = f.r;
        se = fst_of(f, cw.m, o.s.f[1]);
        if (r == '0) begin re = fzero(s); se = o.s; end
        se.c1  = quo[0];
        se.ccm = 3'b111;
        se.cc  = {quo[1], 1'b0, quo[2]};
        if (part) begin se.cc = 3'b010; se.c1 = 1'b0; end
        if (hit || o.s.drop) begin re = o.r; se = o.s; end
    end
    logic        other;
    logic [70:0] r1;
    assign other = near_ && ({r, 1'b0} > {1'b0, d} || ({r, 1'b0} == {1'b0, d} && quo[0]));
    assign r1 = other ? d - r : r;
    always_ff @(posedge clk) begin
        c <= c + 3'd1;
        case (state)
            S_SUB: begin
                // One bit: take the divisor away if that is possible; move on, except after the last one
                if (r >= d) begin r <= n == '0 ? r - d : (r - d) << 1; quo <= {quo[1:0], 1'b1}; end
                else begin r <= n == '0 ? r : r << 1; quo <= {quo[1:0], 1'b0}; end
                n <= n - 7'd1;
                if (n == '0) state <= S_LAST;
            end
            S_LAST: begin                       // FPREM1: the nearest multiple, and the even one of two
                r <= r1;
                if (other) begin s <= !s; quo <= quo + 3'd1; end
                state <= r1[69] || r1 == '0 || hit ? S_TAKE : S_NORM;
            end
            S_NORM: begin
                r <= r[68] ? r << 1 : r << 2;
                e <= e - (r[68] ? 18'd1 : 18'd2);
                if (r[68] || r[67]) state <= S_TAKE;
            end
            S_TAKE: begin state <= S_WAIT; c <= 3'd1; end
            S_WAIT: if (c == 3'd5) state <= S_IDLE;
            default: ;
        endcase
        if (gone) state <= S_IDLE;
        if (start) begin
            o     <= '{v: 1'b1, own: 1'b0, dv: x.dv, tag: x.tag, d: x.d, r: r0, s: s0};
            hit   <= h0;
            s     <= a.s;
            quo   <= '0;
            part  <= !h0 && far >= 19'sd64;
            near_ <= x.fop == F_PREM1 && far < 19'sd64 && !stay;
            d     <= stay ? '1 : {1'b0, b.m, 2'd0};
            r     <= far < 19'sd0 && !stay ? {2'd0, a.m, 1'b0} : {1'b0, a.m, 2'd0};
            n     <= h0 || far < 19'sd0 ? 7'd0 : far >= 19'sd64 ? 7'd32 + 7'(far[4:0]) : far[6:0];
            e     <= far >= 19'sd64 ? a.e - 18'd32 - 18'(far[4:0]) : stay ? a.e : b.e;
            state <= S_SUB;
        end
        if (!rst_n) state <= S_IDLE;
    end
    always_comb begin
        out   = o;
        out.v = state == S_WAIT && c == 3'd5 && !gone;
        out.r = re;
        out.s = se;
    end
endmodule
