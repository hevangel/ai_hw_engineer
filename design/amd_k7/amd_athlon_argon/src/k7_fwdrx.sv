// Receiver of one clock group: both edges of the clock that comes with the data write a ring of eight words, the core reads
// it (specification 5.6, ASSUMPTION A50). The first edge after the start falls (NB figure 8).
//
// Each word has a flag that changes when it is written. Only the flags cross into the core clock, each through two registers;
// the word has been stable since then. The core is more than twice as fast as the words come.
module k7_fwdrx
#(
    parameter int W = 18
) (
    input  logic         fclk,                  // from the pin
    input  logic         clear,                 // while the clock does not run
    input  logic [W-1:0] d,
    input  logic         clk,
    output logic         v,
    output logic [W-1:0] q,
    input  logic         pop
);
    logic [3:0][W-1:0] lo, hi;                  // words 0, 2, 4, 6 and 1, 3, 5, 7
    logic [3:0]        lo_f, hi_f;
    logic [1:0]        lo_n, hi_n;
    // `clear` comes from a register of the core clock and changes only while `fclk` stands still
    /* verilator lint_off SYNCASYNCNET */
    always_ff @(negedge fclk) lo[lo_n] <= d;
    always_ff @(posedge fclk) hi[hi_n] <= d;
    always_ff @(negedge fclk or posedge clear)
        if (clear) begin lo_n <= '0; lo_f <= '0; end
        else begin lo_n <= lo_n + 2'd1; lo_f[lo_n] <= !lo_f[lo_n]; end
    always_ff @(posedge fclk or posedge clear)
        if (clear) begin hi_n <= '0; hi_f <= '0; end
        else begin hi_n <= hi_n + 2'd1; hi_f[hi_n] <= !hi_f[hi_n]; end
    /* verilator lint_on SYNCASYNCNET */

    logic [7:0] f1, f2;
    logic [2:0] r;
    logic       turn;
    always_ff @(posedge clk) begin
        for (int i = 0; i < 4; i++) begin f1[2 * i] <= lo_f[i]; f1[2 * i + 1] <= hi_f[i]; end
        f2 <= f1;
        if (pop && v) begin r <= r + 3'd1; if (r == 3'd7) turn <= !turn; end
        if (clear) begin f1 <= '0; f2 <= '0; r <= '0; turn <= 1'b0; end
    end
    assign v = f2[r] != turn;
    assign q = r[0] ? hi[r[2:1]] : lo[r[2:1]];
endmodule
