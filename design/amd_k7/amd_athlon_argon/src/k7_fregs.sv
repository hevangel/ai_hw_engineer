// The 88 registers of 90 bits: two read ports for each pipe, and write ports for three results and two loads (specification 13.3, A128).
module k7_fregs
    import k7_pkg::*;
(
    input  logic               clk, rst_n,
    input  preg_t [2:0][1:0]   ra,
    output freg_t [2:0][1:0]   rd,
    input  logic [4:0]         we,
    input  preg_t [4:0]        wa,
    input  freg_t [4:0]        wd
);
    freg_t r [FREGS];
    always_comb for (int p = 0; p < 3; p++) for (int i = 0; i < 2; i++) begin
        rd[p][i] = r[ra[p][i]];
        // The result of this clock
        for (int n = 0; n < 3; n++) if (we[n] && wa[n] == ra[p][i]) rd[p][i] = wd[n];
    end
    always_ff @(posedge clk) begin
        for (int n = 0; n < 5; n++) if (we[n]) r[wa[n]] <= wd[n];
        if (!rst_n) for (int i = 3 * LINES; i < FREGS; i++) r[i] <= '0;     // A129: ST(0) to ST(7) are zero
    end
endmodule
