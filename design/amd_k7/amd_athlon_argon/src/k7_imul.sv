// The integer multiplier at pipe 0: 32 bits in four clocks, 8 and 16 bits in three, one new operation per clock.
//
// The low half of two results leaves on the bus of pipe 0. The high half, or an only result, leaves on that of pipe 1
// and belongs to place 1 of the line (specification 8.2).
module k7_imul
    import k7_pkg::*;
(
    input  logic  clk, rst_n,
    input  logic  v, void_,
    input  xop_t  x,
    input  kill_t kill,
    output logic  lo_v, hi_v,                   // the buses are used
    output res_t  lo, hi
);
    typedef struct packed {
        logic        v;
        tag_t        tag;
        logic [1:0]  sz;
        logic        dv, dv2, hi2;
        reg_t        d, d2;
        flags_t      fw2;
        logic [31:0] old, old2;
        logic [63:0] prod;
        logic        over;                      // the high half is more than the sign, or not 0
    } st_t;
    st_t m1, m2, m3, m4, last;

    always_comb begin
        logic        sg;
        logic [32:0] a, b;
        sg = x.op == I_IMUL;
        unique case (x.sz)
            2'd0:    begin a = 33'(x.ah ? x.a[15:8] : x.a[7:0]); b = 33'(x.bh ? x.b[15:8] : x.b[7:0]);
                           if (sg) begin a = 33'(signed'(a[7:0])); b = 33'(signed'(b[7:0])); end end
            2'd1:    begin a = {17'd0, x.a[15:0]}; b = {17'd0, x.b[15:0]};
                           if (sg) begin a = 33'(signed'(x.a[15:0])); b = 33'(signed'(x.b[15:0])); end end
            default: begin a = {sg & x.a[31], x.a}; b = {sg & x.b[31], x.b}; end
        endcase
        m1 = '0;
        m1.v = v && !void_ && !killed(x.tag, kill);
        {m1.tag, m1.sz, m1.dv, m1.dv2, m1.hi2, m1.d, m1.d2, m1.fw2, m1.old, m1.old2} =
            {x.tag, x.sz, x.dv, x.dv2, x.hi2, x.d, x.d2, x.fw2, x.old, x.old2};
        m1.prod = 64'(signed'(a) * signed'(b));
        unique case (x.sz)
            2'd0:    m1.over = m1.prod[15:8]  != (sg ? {8{m1.prod[7]}} : 8'd0);
            2'd1:    m1.over = m1.prod[31:16] != (sg ? {16{m1.prod[15]}} : 16'd0);
            default: m1.over = m1.prod[63:32] != (sg ? {32{m1.prod[31]}} : 32'd0);
        endcase
    end
    // The registers behind the multiplication are for synthesis to move into it
    always_ff @(posedge clk) begin
        m2 <= m1; m3 <= m2; m4 <= m3;
        m3.v <= m2.v && !killed(m2.tag, kill);
        m4.v <= m3.v && m3.sz == 2'd2 && !killed(m3.tag, kill);
        if (!rst_n) {m2.v, m3.v, m4.v} <= '0;
    end

    always_comb begin
        logic [31:0] low, high;
        last = m4.v ? m4 : m3;
        if (!m4.v) last.v = m3.v && m3.sz != 2'd2;
        low = last.prod[31:0]; high = last.prod[63:32];
        // One result: `old2` has the bits that stay
        if (last.sz == 2'd1) begin
            high = {last.old2[31:16], last.prod[31:16]};
            low  = {last.dv ? last.old[31:16] : last.old2[31:16], last.prod[15:0]};
        end
        if (last.sz == 2'd0) low = {last.old[31:16], last.prod[15:0]};
        hi_v = last.v;
        lo_v = last.v && last.dv;
        lo = '0; hi = '0;
        lo.v = lo_v; lo.tag = last.tag; lo.dv = 1'b1; lo.d = last.d; lo.data = low;
        hi.v = hi_v; hi.tag = '{line: last.tag.line, place: 2'd1}; hi.dv = last.dv2; hi.d = last.d2;
        hi.data = last.hi2 ? high : low;
        hi.fw = last.fw2; hi.f.c = last.over; hi.f.o = last.over;
        // ASSUMPTION A26: S, Z and P are those of the low half
        unique case (last.sz)
            2'd0:    begin hi.f.s = last.prod[7];  hi.f.z = last.prod[7:0] == '0; end
            2'd1:    begin hi.f.s = last.prod[15]; hi.f.z = last.prod[15:0] == '0; end
            default: begin hi.f.s = last.prod[31]; hi.f.z = last.prod[31:0] == '0; end
        endcase
        hi.f.p = ~^last.prod[7:0];
    end
endmodule
