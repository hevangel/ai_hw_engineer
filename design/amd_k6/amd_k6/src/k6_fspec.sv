// Operands of the floating-point unit that need no arithmetic, or permit none:
// empty registers, unsupported numbers, NaNs, infinities, zeros. What an instruction does then
// is in the tables of the Pentium manual, volume 3, with FPATAN, FYL2X, FSCALE and the others.
module k6_fspec
    import k6_pkg::*;
(
    input  fd_t         d,
    input  fu_t         a, b,               // ST(0); ST(i) or memory
    input  logic        full,               // no room for a push
    output logic        hit,                // the result is x
    output logic [79:0] x,
    output logic        two,                // and the second one of FPTAN, FSINCOS and FXTRACT is y
    output logic [79:0] y,
    output logic        half,               // the result is pi times
    output logic [1:0]  pis,                // 1, 1/2, 1/4, 3/4
    output logic        neg,                // with this sign
    output logic        ie, de, ze, sf, over,
    output logic        far                 // argument of a trigonometric function out of range
);
    localparam logic [78:0] INFINITY = {15'h7fff, 1'b1, 63'd0}, ONE = {15'h3fff, 1'b1, 63'd0};
    logic       numeric, bothnan, pickb, bad, nan, ud, dd;
    logic       s;                          // sign of a product or quotient
    fu_t        n, m;                       // dividend and divisor
    logic       lone;                       // |a| = 1
    logic       big;                        // |a| > 1

    always_comb begin
        hit   = 1'b0;
        x     = INDEFINITE;
        two   = 1'b0;
        y     = INDEFINITE;
        half  = 1'b0;
        pis   = 2'd0;
        neg   = 1'b0;
        {ie, de, ze, sf, over, far} = '0;
        n     = d.swap ? b : a;
        m     = d.swap ? a : b;
        s     = a.n.s ^ b.n.s;
        lone  = a.n.e == 18'sd0 && a.n.m == {1'b1, 67'd0};
        big   = a.inf || (a.n.e >= 18'sd0 && !lone);
        ud    = d.b || d.mem;
        numeric = !(d.o inside {FO_NOP, FO_XAM, FO_MOV, FO_CONST, FO_CHS, FO_ABS, FO_XCH, FO_FREE, FO_DEC, FO_INC, FO_STLO, FO_STHI,
            FO_BLD, FO_RAWLO, FO_RAWHI, FO_RAWLD, FO_TMP, FO_CLEX, FO_INIT, FO_LDCW});
        bad   = numeric && ((d.a && a.bad) || (ud && b.bad));
        dd    = numeric && ((d.a && a.den && !(d.o inside {FO_ST, FO_IST, FO_BST})) || (ud && b.den));
        nan   = numeric && ((d.a && a.nan) || (ud && b.nan));
        // The NaN with the larger significand; a signaling one gives way to a quiet one
        bothnan = d.a && a.nan && ud && b.nan;
        pickb = !(d.a && a.nan) || (bothnan && (a.snan != b.snan ? a.snan :
            a.x[61:0] != b.x[61:0] ? b.x[61:0] > a.x[61:0] : a.x[79]));
        if ((d.a && a.empty) || (d.b && b.empty) || (d.push && full) || (d.o inside {FO_TAN, FO_SINCOS, FO_XTRACT} && full)) begin
            {hit, two, ie, sf} = 4'b1111;
            over = !((d.a && a.empty) || (d.b && b.empty));
        end else if (bad) {hit, two, ie} = 3'b111;
        else if (nan) begin
            {hit, two} = 2'b11;
            x  = pickb ? b.x : a.x;
            x[62] = 1'b1;
            y  = x;
            ie = (d.a && a.snan) || (ud && b.snan) || d.o inside {FO_COM, FO_TST, FO_IST, FO_BST};
        end else begin
            de = dd;
            unique case (d.o)
                FO_LD: if (b.inf || b.zero) begin
                    hit = 1'b1;
                    x   = b.x;
                end
                FO_ADD, FO_SUB: if (a.inf || b.inf) begin
                    hit = 1'b1;
                    x   = {a.inf ? a.n.s ^ (d.swap && d.o == FO_SUB) : b.n.s ^ (d.o == FO_SUB && !d.swap), INFINITY};
                    ie  = a.inf && b.inf && (s ^ (d.o == FO_SUB));
                end
                FO_MUL: if (a.inf || b.inf || a.zero || b.zero) begin
                    hit = 1'b1;
                    x   = a.inf || b.inf ? {s, INFINITY} : {s, 79'd0};
                    ie  = (a.inf && b.zero) || (a.zero && b.inf);
                end
                FO_DIV: if (n.inf || n.zero || m.inf || m.zero) begin
                    hit = 1'b1;
                    x   = n.inf || m.zero ? {s, INFINITY} : {s, 79'd0};
                    ie  = (n.inf && m.inf) || (n.zero && m.zero);
                    ze  = m.zero && !n.inf && !n.zero;
                    if (ze) de = 1'b0;
                end
                FO_SQRT: if (a.zero || a.inf || a.n.s) begin
                    hit = 1'b1;
                    x   = a.x;
                    ie  = a.n.s && !a.zero;
                end
                FO_RND: if (a.zero || a.inf || a.n.e >= 18'sd63) begin
                    hit = 1'b1;
                    x   = a.x;
                end
                FO_SCALE: if (a.zero || a.inf || b.zero || b.inf || (b.n.e < 18'sd0 && !a.den)) begin
                    hit = 1'b1;
                    x   = b.inf ? {a.n.s, b.n.s ? 79'd0 : INFINITY} : a.x;
                    ie  = b.inf && (b.n.s ? a.inf : a.zero);
                end
                FO_PREM, FO_PREM1: if (a.inf || a.zero || b.inf || b.zero) begin
                    hit = 1'b1;
                    x   = a.x;
                    ie  = a.inf || b.zero;
                end
                FO_XTRACT: if (a.inf || a.zero) begin
                    {hit, two} = 2'b11;
                    x   = {a.zero, INFINITY};
                    y   = a.x;
                    ze  = a.zero;
                end
                FO_SIN, FO_COS, FO_TAN, FO_SINCOS: begin
                    if (a.zero || a.inf) begin
                        {hit, two} = 2'b11;
                        x   = d.o == FO_COS ? {1'b0, ONE} : a.x;
                        y   = {1'b0, ONE};
                        ie  = a.inf;
                    end else if (a.n.e >= 18'sd63) begin
                        far = 1'b1;
                        hit = 1'b1;
                        x   = a.x;
                        de  = 1'b0;
                    end
                end
                // ASSUMPTION A98: outside of -1 to 1 the operand stays
                FO_EXP: if (a.zero || big || (lone && !a.n.s)) begin
                    hit = 1'b1;
                    x   = a.inf && a.n.s ? {1'b1, ONE} : a.x;
                end
                FO_LOG: begin
                    if (a.zero) begin
                        hit = 1'b1;
                        x   = {!b.n.s, INFINITY};
                        ie  = b.zero;
                        ze  = !b.zero && !b.inf;
                        if (ze) de = 1'b0;
                    end else if (a.n.s) {hit, ie} = 2'b11;
                    else if (a.inf || b.inf || b.zero || lone) begin
                        hit = 1'b1;
                        x   = {b.n.s ^ (!big && !lone), a.inf || b.inf ? INFINITY : 79'd0};
                        ie  = (a.inf && b.zero) || (b.inf && lone);
                    end
                end
                FO_LOG1P: if (a.zero || a.inf || b.zero || b.inf) begin
                    hit = 1'b1;
                    x   = {s, a.inf || b.inf ? INFINITY : 79'd0};
                    ie  = a.inf ? a.n.s || b.zero : a.zero && b.inf;
                end
                FO_ATAN: if (a.zero || a.inf || b.zero || b.inf) begin
                    neg  = b.n.s;
                    if (b.zero || (a.inf && !b.inf)) begin
                        half = a.n.s;
                        pis  = 2'd0;
                        hit  = !a.n.s;
                        x    = {b.n.s, 79'd0};
                    end else begin
                        half = 1'b1;
                        pis  = !(a.inf && b.inf) ? 2'd1 : a.n.s ? 2'd3 : 2'd2;
                    end
                end
                FO_ST: if (a.inf || a.zero) begin
                    hit = 1'b1;
                    x   = a.x;
                end
                FO_IST: ie = a.inf || a.n.e >= 18'sd64;
                FO_BST: ie = a.inf || a.n.e >= 18'sd60;
                default: ;
            endcase
            // A denormal number with a leading one, which only memory can bring
            if (d.o inside {FO_SCALE, FO_PREM, FO_PREM1} && hit && x == a.x && a.den && !a.raw) x[64] = 1'b1;
            if (ie) begin
                {hit, two} = 2'b11;
                {x, y} = {2{INDEFINITE}};
                de = 1'b0;
            end
        end
    end
endmodule
