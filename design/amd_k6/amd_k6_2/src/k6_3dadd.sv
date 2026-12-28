// One half of the 3DNow! ALU: sum of two single-precision numbers, comparisons, minimum, maximum and both
// conversions, in two clocks, one started per clock (DS2 table 1).
//
// Rules: 3DN chapter 1 and tables 5 to 12, 19 and 20. An exponent of 0 is zero, results round to nearest or even,
// too large ones become the largest normal number, too small ones zero.
module k6_3dadd (
    input  logic        clk,
    input  logic [7:0]  code,       // suffix byte of the instruction
    input  logic [31:0] a, b,       // destination, source
    input  logic        table_v,    // the result is that of the reciprocal table
    input  logic [31:0] table_res,
    output logic [31:0] res         // one clock later
);
    // ---- First clock: exponents, alignment, addition; everything else is finished here ----
    logic        za, zb, sa, sb, a_big, sub;
    logic [30:0] ma, mb;            // magnitudes; zero whatever the fraction of a zero is
    logic [7:0]  el;
    logic [8:0]  d;
    logic [26:0] upper, lower;      // significand, guard, round
    logic [26:0] shifted;
    logic        sticky;
    logic [31:0] sum;
    logic        sum_s, conv;
    logic [7:0]  sum_e;
    logic        done;
    logic [31:0] fixed;

    assign za = a[30:23] == 8'd0;
    assign zb = b[30:23] == 8'd0;
    assign ma = za ? 31'd0 : a[30:0];
    assign mb = zb ? 31'd0 : b[30:0];
    // PFSUB negates the source, PFSUBR the destination
    assign sa = a[31] ^ (code == 8'haa);
    assign sb = b[31] ^ (code == 8'h9a);
    assign a_big = ma > mb;
    assign sub   = sa ^ sb;
    assign el    = a_big ? a[30:23] : b[30:23];
    assign d     = {1'b0, el} - {1'b0, a_big ? b[30:23] : a[30:23]};
    assign upper = {1'b1, a_big ? a[22:0] : b[22:0], 3'd0};
    assign lower = {1'b1, a_big ? b[22:0] : a[22:0], 3'd0};
    always_comb begin
        shifted = d > 9'd26 ? 27'd0 : lower >> d[4:0];
        sticky  = d > 9'd26 || (shifted << d[4:0]) != lower;
    end

    // Comparisons of sign and magnitude, with +0 = -0
    logic less, same, greater;
    assign same    = ma == mb && (a[31] == b[31] || ma == 31'd0);
    assign greater = !same && (a[31] != b[31] ? b[31] : a[31] ? ma < mb : ma > mb);
    assign less    = !same && !greater;

    // PF2ID
    logic [31:0] whole, integral;
    assign whole = b[30:23] < 8'd127 ? 32'd0 : {1'b1, b[22:0], 8'd0} >> 5'(8'd158 - b[30:23]);
    assign integral = b[30:23] >= 8'd158 ? {b[31], {31{!b[31]}}} : b[31] ? -whole : whole;

    always_comb begin
        conv  = code == 8'h0d;                  // PI2FD
        sum   = sub ? {1'b0, upper, 4'd0} - {1'b0, shifted, sticky, 3'd0} : {1'b0, upper, 4'd0} + {1'b0, shifted, sticky, 3'd0};
        sum_s = a_big ? sa : sb;
        sum_e = el;
        if (conv) begin
            sum   = b[31] ? -b : b;
            sum_s = b[31];
            sum_e = 8'd157;                     // of bit 30
        end
        done  = 1'b1;
        fixed = 32'd0;
        case (code)
            8'h90: fixed = {32{!less}};         // PFCMPGE
            8'ha0: fixed = {32{greater}};       // PFCMPGT
            8'hb0: fixed = {32{same}};          // PFCMPEQ
            8'h94: fixed = less ? {a[31], ma} : {b[31], mb};
            8'ha4: fixed = greater ? {a[31], ma} : {b[31], mb};
            8'h1d: fixed = integral;
            8'h0d: begin
                done  = b == 32'd0;
                fixed = 32'd0;
            end
            default: begin                      // PFADD, PFSUB, PFSUBR, PFACC
                done = za || zb || (sub && ma == mb);
                // Two zeros: AND of the signs. Equal numbers: sign of source 1, which PFSUBR subtracts,
                // so that there it is the sign of source 2
                fixed = za && zb ? {sa && sb, 31'd0} : zb ? {sa, a[30:0]} : za ? {sb, b[30:0]} : {code == 8'haa ? b[31] : a[31], 31'd0};
            end
        endcase
        // A zero is +0
        if (code inside {8'h94, 8'ha4} && fixed[30:0] == 31'd0) fixed = 32'd0;
        if (table_v) begin
            done  = 1'b1;
            fixed = table_res;
        end
    end

    // ---- Second clock: normalization and rounding ----
    logic        r_done, r_s, r_conv;
    logic [31:0] r_fixed, r_sum;
    logic [7:0]  r_e;
    always_ff @(posedge clk) {r_done, r_fixed, r_sum, r_s, r_e, r_conv} <= {done, fixed, sum, sum_s, sum_e, conv};

    logic [4:0]        lz;
    logic [31:0]       norm;
    logic [24:0]       up;
    logic signed [9:0] e;
    always_comb begin
        lz = 5'd0;
        for (int i = 0; i < 32; i++) if (r_sum[i]) lz = 5'(31 - i);
        norm = r_sum << lz;
        up   = {1'b0, norm[31:8]} + 25'(!r_conv && norm[7] && (norm[6:0] != 7'd0 || norm[8]));
        // Bit 30 of the sum has the weight of the larger exponent
        e    = $signed({2'b00, r_e}) + 10'sd1 - $signed({5'd0, lz}) + $signed({9'd0, up[24]});
        if (r_done) res = r_fixed;
        else if (e >= 10'sd255) res = {r_s, 31'h7f7fffff};
        else if (e <= 10'sd0) res = {r_s, 31'd0};
        else res = {r_s, e[7:0], up[22:0]};     // up[24]: the fraction is zero
    end
endmodule
