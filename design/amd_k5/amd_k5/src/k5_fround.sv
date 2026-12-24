// Rounding of a normalized FP value to 24, 53 or 64 bits with the exponent
// range of the destination. Exponents carry the internal bias FFFFh, so
// denormal results stay normalized and only the rounding position moves.
module k5_fround (
    input  logic        s,
    input  logic signed [19:0] e,
    input  logic [63:0] m,
    input  logic        g, st,          // guard and sticky bits below m
    input  logic [1:0]  prec,           // 0: 24, 2: 53, 3 (and 1): 64 bits
    input  logic [1:0]  rc,
    input  logic signed [19:0] emin, emax,
    input  logic        umask, omask,   // exception masked
    output logic signed [19:0] eo,
    output logic [63:0] mo,
    output logic        zero, inf,
    output logic        pe, ue, oe, up
);
    localparam logic signed [19:0] WRAP = 20'sd24576;
    logic [6:0] n, p;
    logic signed [19:0] d;
    logic [67:0] v, one, msk, r;
    logic tiny, half, low, inc, c0, h0, l0, i0;
    logic [67:0] m0;
    function automatic logic roundup(input logic sg, input logic lsb, input logic h, input logic l, input logic [1:0] c);
        case (c)
            0: return h && (l || lsb);
            1: return sg && (h || l);
            2: return !sg && (h || l);
            default: return 0;
        endcase
    endfunction
    always_comb begin
        n = prec == 0 ? 7'd40 : prec == 2 ? 7'd11 : 7'd0;
        v = {2'b0, m, g, st};
        // Tininess is detected after rounding with an unbounded exponent.
        m0 = (68'd1 << (n + 7'd2)) - 68'd1;
        h0 = |(v & (68'd1 << (n + 7'd1)));
        l0 = |(v & (m0 >> 1));
        i0 = roundup(s, |(v & (68'd1 << (n + 7'd2))), h0, l0, rc);
        c0 = i0 && &(v[65:0] | m0[65:0]);
        d = emin - e;
        tiny = d > 0 && !(d == 1 && c0);
        p = !(d > 0 && umask) ? n : d > 65 - 20'(n) ? 7'd65 : n + d[6:0];
        one = 68'd1 << (p + 7'd2);
        msk = one - 68'd1;
        half = |(v & (68'd1 << (p + 7'd1)));
        low = |(v & (msk >> 1));
        inc = roundup(s, |(v & one), half, low, rc);
        r = (v & ~msk) + (inc ? one : 68'd0);
        pe = half || low;
        up = inc;
        zero = 0; inf = 0;
        eo = e; mo = r[65:2];
        if (p >= 64) begin
            zero = !inc;
            mo = 64'h8000000000000000;
            eo = emin + 20'(n) - 20'sd63;
        end else if (r[66]) begin mo = 64'h8000000000000000; eo = e + 20'sd1; end
        ue = tiny && (pe || !umask);
        // FSCALE can leave the range even after the adjustment by 24576: zero or infinity then.
        if (tiny && !umask) begin
            eo = eo + WRAP;
            if (eo < emin) begin zero = 1; pe = 1; up = 0; end
        end
        oe = !zero && !(tiny && !umask) && eo > emax;
        if (oe) begin
            if (!omask) begin
                eo = eo - WRAP;
                if (eo > emax) begin inf = 1; pe = 1; up = 1; end
            end else begin
                pe = 1;
                inf = rc == 0 || (rc == 1 && s) || (rc == 2 && !s);
                up = inf;
                eo = emax;
                mo = 64'hffffffffffffffff << n;
            end
        end
    end
endmodule
