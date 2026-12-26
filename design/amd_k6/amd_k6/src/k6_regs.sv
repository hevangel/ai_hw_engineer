// The 24 committed integer registers: 0 to 7 of the x86, 8 to 23 scratch.
// Register 15 reads as zero. For MMX instructions 24 to 31 are MM0 to MM7,
// which are kept by the floating-point unit, and T1 and T2 have upper halves.
module k6_regs
    import k6_pkg::*;
(
    input  logic             clk,
    input  logic [8:0][4:0]  ra,
    output logic [8:0][31:0] rd,
    input  logic [3:0]       we,         // in program order, the last write wins
    input  logic [3:0][4:0]  wa,
    input  logic [3:0][2:0]  wbm,        // bytes 31:16, 15:8, 7:0
    input  logic [3:0][31:0] wd,
    // Upper halves, and the MMX registers
    output logic [8:0][31:0] rdh,
    input  logic [3:0][31:0] wdh,
    input  logic [7:0][63:0] mm_rf,
    output logic [3:0]       mm_we,
    output logic [3:0][2:0]  mm_wa,
    output logic [3:0][63:0] mm_wd
);
    logic [31:0] r [24];
    logic [31:0] h1, h2;                 // of T1 and T2
    always_comb
        for (int i = 0; i < 9; i++) begin
            rd[i]  = ra[i] == T0 || ra[i] > 5'd23 ? 32'd0 : r[ra[i]];
            rdh[i] = ra[i] == T1 ? h1 : ra[i] == T2 ? h2 : 32'd0;
            if (ra[i] >= MM0) {rdh[i], rd[i]} = mm_rf[ra[i][2:0]];
        end
    always_comb
        for (int i = 0; i < 4; i++) begin
            mm_we[i] = we[i] && wa[i] >= MM0;          // again while its group waits: harmless
            mm_wa[i] = wa[i][2:0];
            mm_wd[i] = {wdh[i], wd[i]};
        end
    always_ff @(posedge clk)
        for (int i = 0; i < 4; i++) if (we[i]) begin
            if (wa[i] == T1) h1 <= wdh[i];
            if (wa[i] == T2) h2 <= wdh[i];
        end
    always_ff @(posedge clk)
        for (int i = 0; i < 4; i++) if (we[i] && wa[i] < 5'd24) begin
            if (wbm[i][0]) r[wa[i]][7:0]   <= wd[i][7:0];
            if (wbm[i][1]) r[wa[i]][15:8]  <= wd[i][15:8];
            if (wbm[i][2]) r[wa[i]][31:16] <= wd[i][31:16];
        end
endmodule
