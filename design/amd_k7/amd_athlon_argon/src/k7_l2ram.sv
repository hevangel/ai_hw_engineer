// Port to the RAMs of the L2: one line or one quadword at a time, with check bits, on their slower clock (specification 9.8).
module k7_l2ram
    import k7_pkg::*;
(
    input  logic         clk, rst_n,
    input  logic [1:0]   ratio,                 // of the core clock: 1/2, 2/5, 1/3, 2/3
    // `go` when `idle`
    input  logic         go, wr, single,        // single: only quadword `n`
    input  logic [12:0]  row,                   // way, set
    input  logic [2:0]   n,
    output logic         idle, done,
    output logic [2:0]   w_n,                   // the quadword that is written next
    input  logic [63:0]  w_d,
    output logic         r_v,
    output logic [2:0]   r_n,
    output logic [63:0]  r_d,
    output logic         one, two,              // wrong bits
    // RAMs. They and the outputs change with the clock after `tick`
    output logic         tick, ce, we,
    output logic [15:0]  a,
    output logic [71:0]  d,
    input  logic [71:0]  q
);
    // ---- Clock ----
    logic [2:0] phase;
    always_comb
        unique case (ratio)
            2'd0: tick = phase == 3'd1;
            2'd1: tick = phase inside {3'd1, 3'd4};
            2'd2: tick = phase == 3'd2;
            2'd3: tick = phase inside {3'd0, 3'd2};
        endcase
    always_ff @(posedge clk)
        if (!rst_n || phase >= (ratio == 2'd0 ? 3'd1 : ratio == 2'd1 ? 3'd4 : 3'd2)) phase <= '0;
        else phase <= phase + 3'd1;

    logic        busy, w, more;                 // more: addresses are left
    logic [12:0] at;
    logic [2:0]  k, last;
    logic [2:0]  gap;                           // clocks of the RAMs that must pass at the end
    logic [1:0]  v;                             // reads under way
    logic [1:0][2:0] vn;
    logic [71:0] raw;
    logic [7:0]  c;
    logic        e1, e2;
    k7_ecc u_ecc (.d(w_d), .c, .in(raw), .q(r_d), .one(e1), .two(e2));
    assign idle = !busy;
    assign w_n  = k;
    assign one  = r_v && e1;
    assign two  = r_v && e2;
    always_ff @(posedge clk) begin
        r_v <= 1'b0; done <= 1'b0;
        if (go) begin
            busy <= 1'b1; w <= wr; more <= 1'b1; at <= row; k <= single ? n : 3'd0; last <= single ? n : 3'd7; gap <= wr ? 3'd1 : 3'd3;
        end
        if (tick) begin
            ce <= 1'b0; we <= 1'b0;
            v <= {v[0], 1'b0}; vn[1] <= vn[0];
            if (busy && more) begin
                ce <= 1'b1; we <= w; a <= {at, k}; d <= {c, w_d};
                v[0] <= !w; vn[0] <= k;
                k <= k + 3'd1; more <= k != last;
            end
            if (v[1]) begin raw <= q; r_v <= 1'b1; r_n <= vn[1]; end
            if (busy && !more) begin
                gap <= gap - 3'd1;
                if (gap == 3'd1) begin busy <= 1'b0; done <= 1'b1; end
            end
        end
        if (!rst_n) begin busy <= 1'b0; ce <= 1'b0; we <= 1'b0; v <= '0; end
    end
endmodule
