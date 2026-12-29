// True LRU of N entries: `m[i][j]` says that i was used after j. In one clock port 1 counts as the later one.
module k7_lru #(
    parameter int N = 4,
    parameter int P = 2
) (
    input  logic                 clk, rst_n,
    input  logic [P-1:0][N-1:0]  used,          // one entry each, or none
    input  logic [N-1:0]         valid,
    output logic [N-1:0]         victim         // a free entry, or the least recently used one
);
    logic [N-1:0][N-1:0] m, n;
    always_comb begin
        n = m;
        for (int p = 0; p < P; p++)
            for (int i = 0; i < N; i++) if (used[p][i])
                for (int j = 0; j < N; j++) begin n[i][j] = 1'b1; n[j][i] = 1'b0; end
        for (int i = 0; i < N; i++) n[i][i] = 1'b0;
        victim = '0;
        if (&valid) for (int i = 0; i < N; i++) victim[i] = m[i] == '0;
        else for (int i = N - 1; i >= 0; i--) if (!valid[i]) victim = N'(1) << i;
        victim = victim & (~victim + N'(1));    // at most one, also before the first use
    end
    always_ff @(posedge clk) begin
        m <= n;
        if (!rst_n)
            for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) m[i][j] <= i > j;
    end
endmodule
