// Check bits of the system bus: generation, correction of one wrong bit of 72, detection of two (specification 5.3).
//
// ASSUMPTION A53: the code is EV6 table 8-2. Its columns are printed from bit 0 to the left; here bit 0 is on the right.
module k7_secc
(
    input  logic [63:0] d,
    output logic [7:0]  c,
    // Check
    input  logic [63:0] in,
    input  logic [7:0]  in_c,
    output logic [63:0] q,
    output logic        one, two
);
    localparam logic [7:0][63:0] ROW = {
        64'h00ffff00ff0000ff, 64'hff0000ffff0000ff, 64'hff00ff00ff00ff00, 64'hc0fcc0fcc0fcc0fc,
        64'h38e338e338e338e3, 64'ha699a699a699a699, 64'h1557155715571557, 64'hb4d1b4d14b2e4b2e};
    logic [7:0] s;
    always_comb begin
        for (int k = 0; k < 8; k++) begin
            c[k] = ^(d & ROW[k]);
            s[k] = ^(in & ROW[k]) ^ in_c[k];
        end
        // Each data bit and each check bit counts in an odd number of check bits
        one = ^s; two = s != '0 && !(^s);
        for (int i = 0; i < 64; i++) begin
            logic [7:0] col;
            for (int k = 0; k < 8; k++) col[k] = ROW[k][i];
            q[i] = in[i] ^ (s == col);
        end
    end

`ifdef FORMAL
    // Any two of the bits may be wrong. For zeros: all functions are sums, so other data only add what has no syndrome
    logic [71:0] f_e;
    assign f_e = {in_c, in} ^ {c, d};
    always_comb begin
        assume ($countones(f_e) <= 2 && d == '0);
        if ($countones(f_e) == 0) assert (!one && !two);
        if ($countones(f_e) == 1) assert (one && !two);
        if ($countones(f_e) <= 1) assert (q == d);
        if ($countones(f_e) == 2) assert (two && !one);
    end
    (* keep *) logic cov;
    assign cov = two;
`endif
endmodule
