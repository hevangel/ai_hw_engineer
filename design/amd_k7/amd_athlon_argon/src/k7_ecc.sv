// Check bits for 64 bits: corrects one wrong bit of the 72 and detects two (specification 9.8).
//
// ASSUMPTION A47: a code after Hsiao. Each data bit counts in three check bits, the last eight in five, always another choice.
module k7_ecc
(
    input  logic [63:0] d,
    output logic [7:0]  c,
    // Check
    input  logic [71:0] in,                     // check bits, data
    output logic [63:0] q,
    output logic        one, two
);
    typedef logic [63:0][7:0] cols_t;
    function automatic cols_t columns();
        cols_t h;
        int    n;
        n = 0; h = '0;
        for (int w = 3; w <= 5; w += 2)
            for (int x = 0; x < 256; x++) if (32'($countones(8'(x))) == w && n < 64) begin h[n] = 8'(x); n++; end
        return h;
    endfunction
    localparam cols_t H = columns();

    logic [7:0] s;
    always_comb begin
        c = '0; s = in[71:64];
        for (int i = 0; i < 64; i++) begin
            if (d[i]) c = c ^ H[i];
            if (in[i]) s = s ^ H[i];
        end
        one = ^s; two = s != '0 && !(^s);
        for (int i = 0; i < 64; i++) q[i] = in[i] ^ (s == H[i]);
    end

`ifdef FORMAL
    // Any two of the bits may be wrong. For zeros: all functions are sums, so other data only add what has no syndrome.
    // test_types.py tries all pairs with random data
    logic [71:0] f_e;
    always_comb begin
        assume ($countones(f_e) <= 2 && d == '0);
        if ($countones(f_e) == 0) assert (!one && !two);
        if ($countones(f_e) == 1) assert (one && !two);
        if ($countones(f_e) <= 1) assert (q == d);
        if ($countones(f_e) == 2) assert (two && !one);
    end
    assign f_e = in ^ {c, d};                   // `in` is free, and so are the wrong bits
    (* keep *) logic cov;
    assign cov = two;
`endif
endmodule
