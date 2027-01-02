// One half of the multiplier for 3DNow!: PFMUL and the three steps of the reciprocal iterations, in two clocks, one
// started per clock.
//
// Hot Chips 10: the first step rounds the product b * x, which is close to 1, to 32 bits and inverts it, which is 2 - b * x.
// Eight leading bits are known to be equal and are left out, so 24 bits remain. The second step puts them back,
// multiplies with x and adds a fixed bias before it rounds. The square root step has half of 3 - b * x^2 (US 6,115,733).
// Own: the 24 bits are the fraction and the last bit of the exponent, which is 7Fh or 7Eh: the value is
// 1.00000000f or 0.11111111f.
module k6_3dmul
#(
    // ASSUMPTION A216: chosen by tests over all fractions, as US 6,115,733 does. In units of 2^-54
    parameter logic [31:0] BIAS = 32'h00c0_0000
) (
    input  logic        clk,
    input  logic [7:0]  code,       // suffix byte of the instruction
    input  logic [31:0] a, b,       // destination, source
    output logic [31:0] res         // one clock later
);
    localparam logic [7:0] IT1 = 8'ha6, SQ1 = 8'ha7, IT2 = 8'hb6;

    // ---- First clock: the product ----
    logic [31:0] x;                 // 1.31
    logic [55:0] p;                 // 2.54
    logic [7:0]  c;
    logic        zero, s;
    logic signed [9:0] e;
    // The result of a first step has 24 of its 32 bits in the register
    assign x = code == IT2 ? {a[23], {8{!a[23]}}, a[22:0]} : {1'b1, a[22:0], 8'd0};
    always_ff @(posedge clk) begin
        p    <= x * {1'b1, b[22:0]};
        c    <= code;
        zero <= a[30:23] == 8'd0 || b[30:23] == 8'd0;
        s    <= a[31] ^ b[31];
        e    <= $signed({2'b00, b[30:23]}) + (code == IT2 ? 10'sd0 : $signed({2'b00, a[30:23]}) - 10'sd127);
    end

    // ---- Second clock: rounding ----
    logic [55:0]       t;
    logic [54:0]       n;           // with its leading one in bit 54
    logic [24:0]       up;
    logic signed [9:0] en;
    logic [55:0]       q;
    logic [31:0]       half;
    logic [31:0]       inv;
    always_comb begin
        // First steps: b * x is close to 1, so the exponents tell whether the product of the significands is close
        // to 1 or to 2. In 1.31
        q    = e[0] ? {p[54:0], 1'b0} : p;
        half = q[55:24] + 32'(q[23]);
        inv  = ~half;
        if (c == SQ1) inv = {inv[31], !inv[31], inv[30:1]};     // (1 + inv) / 2
        t = c == IT2 ? p + 56'(BIAS) : p;
        // The product of a second step can be less than one
        n  = t[55] ? t[55:1] | 55'(t[0]) : t[54] ? t[54:0] : t[54:0] << 1;
        en = e + $signed({9'd0, t[55]}) - $signed({9'd0, !t[55] && !t[54]});
        up = {1'b0, n[54:31]} + 25'(n[30] && (n[29:0] != 30'd0 || n[31]));
        en = en + $signed({9'd0, up[24]});
        if (zero) res = {s, 31'd0};
        else if (c inside {IT1, SQ1}) res = {8'h3f, inv[31], inv[22:0]};
        else if (en >= 10'sd255) res = {s, 31'h7f7fffff};
        else if (en <= 10'sd0) res = {s, 31'd0};
        else res = {s, en[7:0], up[22:0]};
    end
endmodule
