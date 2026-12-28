// The second clock of an operation of the floating-point unit: moves the leading one
// to its place and rounds to the precision and range of the destination.
//
// A result below the range comes twice: first `again` tells how it has to be
// shifted, then it is rounded where it is.
module k6_fround
    import k6_pkg::*;
(
    input  fx_t          a,
    input  logic         low,               // second time: do not move it
    input  logic [6:0]   p,                 // bits of precision: 24, 53, 64, 68
    input  logic [1:0]   rc,
    input  logic signed [17:0] emin, emax,
    input  logic         free,              // for the unit itself: any exponent will do
    input  logic         om, um,            // exception masked
    output logic         again,
    output fx_t          shifted,
    output fn_t          r,
    output logic         sub,               // r has the lowest exponent and no leading one
    output logic         inf, oe, ue, pe, up
);
    function automatic logic [7:0] zeros(logic [139:0] v);
        zeros = 8'd140;
        for (int i = 0; i < 140; i++) if (v[i]) zeros = 8'(139 - i);
    endfunction
    logic [7:0]         n;
    logic [139:0]       x, y;
    logic signed [17:0] e, e2, by;
    logic [68:0]        one, m;
    logic               half, rest, last, tiny, lost;
    logic [139:0]       below;
    localparam logic signed [17:0] WRAP = 18'sd24576;
    always_comb begin
        n    = low ? 8'd1 : zeros(a.x);
        x    = a.x << n;
        e    = a.e + 18'sd1 - 18'(n);
        // One in the last place, among the upper 68 bits
        one  = 69'd1 << (7'd68 - p);
        last = (x[139:72] & one[67:0]) != '0;
        below = {140{1'b1}} >> p;                               // bits that go away
        y    = x & below;
        half = (y & ~(below >> 1)) != '0;
        rest = (y & (below >> 1)) != '0 || a.st;
        pe   = half || rest;
        unique case (rc)
            2'd0: up = half && (rest || last);
            2'd1: up = a.s && pe;
            2'd2: up = !a.s && pe;
            2'd3: up = 1'b0;
        endcase
        m    = {1'b0, x[139:72] & ~below[139:72]} + (up ? one : 69'd0);
        e2   = m[68] ? e + 18'sd1 : e;
        tiny = !free && !low && e2 < emin;
        by   = emin - e;
        // Tiny and masked: put it where the lowest exponent wants it
        again   = tiny && um;
        lost    = (by > 18'sd139 && x != '0) || (x & ~({140{1'b1}} << by[7:0])) != '0;
        shifted = '{a.s, emin, by > 18'sd139 ? '0 : (x >> by[7:0]) >> 1, a.st || lost || (by <= 18'sd139 && ((x >> by[7:0]) & 140'd1) != 140'd0)};
        r    = '{m == 69'd0, a.s, e2, m[68] ? {1'b1, 67'd0} : m[67:0]};
        sub  = low && !m[68] && !m[67];
        ue   = low ? pe : tiny;
        oe   = !free && !low && e2 > emax;
        inf  = 1'b0;
        if (tiny && !um) begin
            r.e = e2 + WRAP;
            if (r.e < emin) begin                               // FSCALE can go farther than that
                r.z = 1'b1;
                {pe, up} = 2'b10;
            end
        end
        if (oe) begin
            if (!om) begin
                r.e = e2 - WRAP;
                if (r.e > emax) {inf, pe, up} = 3'b111;
            end else begin
                pe  = 1'b1;
                inf = rc == 2'd0 || (rc == 2'd1 && a.s) || (rc == 2'd2 && !a.s);
                up  = inf;
                r.e = emax;
                r.m = ~below[139:72];
            end
        end
    end
endmodule
