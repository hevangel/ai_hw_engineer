// The integer divider at pipe 0: one quotient bit per clock, one division at a time (specification 8.9).
//
// The dividend is C and A, or the 16 bits of A if the operand has 8. The quotient leaves on the bus of pipe 0, the remainder on
// that of pipe 1 for place 1 of the line; both fill 32 bits. `soon` comes six clocks before and reserves the buses.
module k7_idiv
    import k7_pkg::*;
(
    input  logic  clk, rst_n,
    input  logic  v, void_,
    input  xop_t  x,
    input  kill_t kill,
    output logic  busy,                         // no other division may be chosen
    output logic  soon, done,
    output res_t  lo, hi,
    output flt_t  flt                           // in the clock of `done`
);
    logic        run, sg, neg_q, neg_r, over;
    tag_t        tag;
    reg_t        d, d2;
    logic [1:0]  sz;
    logic [5:0]  n, w;
    logic [31:0] b, quo;
    logic [32:0] rem;

    // The operands, with their magnitudes at the top of 64 bits
    logic [63:0] num, mag;
    logic [31:0] den;
    logic        s_n, s_d, start;
    always_comb begin
        start = v && !void_ && !killed(x.tag, kill);
        unique case (x.sz)
            2'd0:    begin num = {x.a[15:0], 48'd0};              den = {x.bh ? x.b[15:8] : x.b[7:0], 24'd0}; end
            2'd1:    begin num = {x.old2[15:0], x.a[15:0], 32'd0}; den = {x.b[15:0], 16'd0}; end
            default: begin num = {x.old2, x.a};               den = x.b; end
        endcase
        s_n = x.op == I_IDIV && num[63];
        s_d = x.op == I_IDIV && den[31];
        mag = s_n ? -num : num;
        den = s_d ? -den : den;
    end

    // One step: the remainder and the next bit
    logic [32:0] next, diff;
    logic        more;
    always_comb begin
        next = {rem[31:0], quo[31]};
        diff = next - {1'b0, b};
        w    = sz == 2'd0 ? 6'd8 : sz == 2'd1 ? 6'd16 : 6'd32;
        more = n < w;
    end
    always_ff @(posedge clk) begin
        n <= n + 6'd1;
        if (more) begin
            rem <= next >= {1'b0, b} ? diff : next;
            quo <= {quo[30:0], next >= {1'b0, b}};
        end
        if (done || killed(tag, kill)) run <= 1'b0;
        if (start && !run) begin
            run <= 1'b1; n <= '0; tag <= x.tag; d <= x.d; d2 <= x.d2; sz <= x.sz; sg <= x.op == I_IDIV;
            neg_q <= s_n != s_d; neg_r <= s_n;
            b <= den; rem <= {1'b0, mag[63:32]}; quo <= mag[31:0];
            // Also a division by 0
            over <= mag[63:32] >= den;
        end
        if (!rst_n) run <= 1'b0;
    end
    assign busy = run || v;

    // Dividend and divisor were moved up by 24 or 16 bits: so is the remainder, and the quotient has its own bits at the bottom
    logic [31:0] q, r, sign, low, top;
    always_comb begin
        done = run && n == w + (sg ? 6'd7 : 6'd5) && !killed(tag, kill);
        soon = run && (sg ? n == w + 6'd1 : n == w - 6'd1);
        sign = sz == 2'd0 ? 32'h0000_0080 : sz == 2'd1 ? 32'h0000_8000 : 32'h8000_0000;
        low  = sz == 2'd0 ? 32'h0000_00ff : sz == 2'd1 ? 32'h0000_ffff : 32'hffff_ffff;
        top  = sz == 2'd0 ? rem[31:0] >> 24 : sz == 2'd1 ? rem[31:0] >> 16 : rem[31:0];
        q    = quo & low;
        r    = neg_r ? -top & low : top;
        lo = '0; hi = '0;
        lo.v = done; lo.tag = tag; lo.dv = 1'b1; lo.d = d; lo.data = neg_q ? -q & low : q;
        hi.v = done; hi.tag = '{line: tag.line, place: 2'd1}; hi.dv = 1'b1; hi.d = d2; hi.data = r;
        flt  = '{v: done && (over || (sg && (neg_q ? q > sign : q >= sign))), tag: tag, exc: X_DE};
    end
endmodule
