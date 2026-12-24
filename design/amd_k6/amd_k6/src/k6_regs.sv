// The 24 committed integer registers: 0 to 7 of the x86, 8 to 23 scratch.
// Register 15 reads as zero.
module k6_regs
    import k6_pkg::*;
(
    input  logic             clk,
    input  logic [8:0][4:0]  ra,
    output logic [8:0][31:0] rd,
    input  logic [3:0]       we,         // in program order, the last write wins
    input  logic [3:0][4:0]  wa,
    input  logic [3:0][2:0]  wbm,        // bytes 31:16, 15:8, 7:0
    input  logic [3:0][31:0] wd
);
    logic [31:0] r [24];
    always_comb
        for (int i = 0; i < 9; i++) rd[i] = ra[i] == T0 || ra[i] > 5'd23 ? 32'd0 : r[ra[i]];
    always_ff @(posedge clk)
        for (int i = 0; i < 4; i++) if (we[i] && wa[i] < 5'd24) begin
            if (wbm[i][0]) r[wa[i]][7:0]   <= wd[i][7:0];
            if (wbm[i][1]) r[wa[i]][15:8]  <= wd[i][15:8];
            if (wbm[i][2]) r[wa[i]][31:16] <= wd[i][31:16];
        end
endmodule
