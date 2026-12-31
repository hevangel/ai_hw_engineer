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

`ifdef F_LRU                                    // proved alone, with four entries
    // Always a complete order, so that there is always one victim. A user may name two entries in one clock through two ports
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb begin
        assume (rst_n == past);
        for (int p = 0; p < P; p++) assume ((used[p] & (used[p] - N'(1))) == '0);
    end
    always_comb if (past) begin
        for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) begin
            if (i != j) assert (m[i][j] != m[j][i]);
            else assert (!m[i][i]);
            for (int k = 0; k < N; k++) if (m[i][j] && m[j][k]) assert (m[i][k]);
        end
        assert (victim != '0 && (victim & (victim - N'(1))) == '0);
        for (int i = 0; i < N; i++) for (int j = 0; j < N; j++) if (&valid && victim[i] && i != j) assert (m[j][i]);
    end
    (* keep *) logic cov;
    assign cov = past && (&valid) && victim[1] && m[0][2] && m[2][3];
`endif
endmodule
