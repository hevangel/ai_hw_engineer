// Store queue of the K6: seven entries of up to eight bytes within a quadword, and
// behind it the second stage of store commitment (US 6,195,744, VIII.A).
// An entry leaves the queue when its store commits, so the queue holds only
// stores that can still be discarded.
module k6_storeq
    import k6_pkg::*;
(
    input  logic          clk, rst_n, kill,
    // From the store unit; a store that crosses a quadword comes in two parts
    input  logic          put, put_last,
    input  logic [28:0]   put_a,
    input  logic [7:0]    put_be,
    input  logic [63:0]   put_data,
    input  logic          put_pcd, put_pwt, put_ms,
    // A wrong branch: the youngest stores go
    input  logic          drop, drop_open,  // also one of which only the first part is there
    input  logic [2:0]    drop_n,           // so many complete ones
    output logic          full, empty,
    // Commitment
    input  logic          st_go,           // the oldest store commits
    output logic          st_adv,          // its last part moves on now
    output logic [28:0]   front_a,
    output logic          c2_v,            // stage 2
    output logic [28:0]   c2_a,
    output logic [7:0]    c2_be,
    output logic [63:0]   c2_data,
    output logic          c2_pcd, c2_pwt, c2_ms, c2_last,
    input  logic          c2_done,
    // Look-up for a load among the stores that are older
    input  logic [28:0]   l_a,
    input  logic [7:0]    l_be,
    input  logic [2:0]    l_skip,          // complete stores in the queue that are younger
    input  logic          l_open,          // so is one of which only the first part is there
    output logic          l_any, l_all,    // the youngest that matches has some bytes, all bytes
    output logic [63:0]   l_data
);
    typedef struct packed {
        logic        last;
        logic [28:0] a;
        logic [7:0]  be;
        logic [63:0] data;
        logic        pcd, pwt;
        logic        ms;                   // not memory: no load looks here
    } sq_t;
    sq_t [6:0]  q;                         // 0 is the oldest
    sq_t        c2;
    logic [2:0] n;
    logic       pop;

    assign full    = n == 3'd7;
    assign empty   = n == 3'd0;
    assign front_a = q[0].a;
    assign pop     = st_go && !empty && (!c2_v || c2_done);
    assign st_adv  = !empty && (!c2_v || c2_done) && q[0].last;
    assign {c2_a, c2_be, c2_data, c2_pcd, c2_pwt, c2_ms, c2_last} = {c2.a, c2.be, c2.data, c2.pcd, c2.pwt, c2.ms, c2.last};

    always_comb begin
        logic [2:0] skip;
        logic       young;
        l_any  = 1'b0;
        l_all  = 1'b0;
        l_data = c2.data;
        if (c2_v && !c2.ms && c2.a == l_a && (c2.be & l_be) != 8'd0) begin
            l_any = 1'b1;
            l_all = (l_be & ~c2.be) == 8'd0;
        end
        // From the youngest on: which are older than the load?
        skip  = l_skip;
        young = l_open;
        begin
            logic [6:0] older;
            for (int i = 6; i >= 0; i--) begin
                if (3'(i) < n && q[i].last) begin
                    young = skip != 3'd0;
                    if (young) skip--;
                end
                older[i] = 3'(i) < n && !young;
            end
            for (int i = 0; i < 7; i++)
                if (older[i] && !q[i].ms && q[i].a == l_a && (q[i].be & l_be) != 8'd0) begin
                    l_any  = 1'b1;
                    l_all  = (l_be & ~q[i].be) == 8'd0;
                    l_data = q[i].data;
                end
        end
    end

    logic [2:0] gone;                      // entries that are dropped
    always_comb begin
        logic [2:0] skip;
        logic       young;
        gone  = 3'd0;
        skip  = drop_n;
        young = drop_open;
        for (int i = 6; i >= 0; i--)
            if (3'(i) < n) begin
                if (q[i].last) begin
                    young = skip != 3'd0;
                    if (young) skip--;
                end
                if (young && drop) gone++;
            end
    end

    always_ff @(posedge clk) begin
        if (pop) for (int i = 0; i < 6; i++) q[i] <= q[i + 1];
        if (put) q[n - 3'(pop)] <= '{put_last, put_a, put_be, put_data, put_pcd, put_pwt, put_ms};
        n <= kill ? 3'd0 : n + 3'(put) - 3'(pop) - gone;
        if (pop) c2 <= q[0];
        c2_v <= pop || (c2_v && !c2_done);
        if (!rst_n) begin
            n    <= 3'd0;
            c2_v <= 1'b0;
        end
    end
`ifdef FORMAL
    logic [2:0] f_whole;                 // complete stores in the queue
    always_comb begin
        f_whole = 3'd0;
        for (int i = 0; i < 7; i++) f_whole += 3'(3'(i) < n && q[i].last);
    end
    logic       f_dropped, f_opened;
    logic [2:0] f_left;
    always_ff @(posedge clk) begin
        f_dropped <= rst_n && drop && !kill;
        f_opened  <= drop_open;
        f_left    <= f_whole - drop_n - 3'(pop && q[0].last) + 3'(put && put_last);
    end
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_comb assume (rst_n == past);
    always_comb begin
        assume (!put || (!full && !kill));
        assume (!st_go || !empty);
        assume (!c2_done || c2_v);
        // A drop takes only stores that have not committed. A store that comes in the same clock is older
        // than the branch, so none that is in the queue goes then. A part of one is kept only for an older
        // store that is between its two parts, and then there is nothing behind it
        assume (!drop || (gone <= n - 3'(pop) && drop_n <= f_whole - 3'(pop && q[0].last)));
        assume (!drop || !put || (drop_n == 3'd0 && !drop_open));
        assume (!drop || drop_open || drop_n == 3'd0);
        assume (!(drop && st_go) || gone < n);
    end
    // Any one store that enters: it stays as it is, keeps its place and leaves in order
    // Any constant: what an input happens to be during reset
    logic [7:0] f_num, f_cnt;
    logic       f_pick;
    always_ff @(posedge clk) if (!rst_n) f_num <= put_data[7:0];
    always_ff @(posedge clk) f_cnt <= !rst_n ? 8'd0 : f_cnt + 8'(put);
    assign f_pick = f_cnt == f_num;
    logic       f_q, f_c2;               // in the queue, in stage 2
    logic [2:0] f_at;                    // so many are older
    sq_t        f_e;
    always_ff @(posedge clk)
        if (!rst_n) {f_q, f_c2} <= 2'b00;
        else begin
            if (put && f_pick && !f_q && !f_c2) begin
                f_q  <= 1'b1;
                f_at <= n - 3'(pop);
                f_e  <= '{put_last, put_a, put_be, put_data, put_pcd, put_pwt, put_ms};
            end else if (f_q) begin
                f_q  <= !(kill || (pop && f_at == 3'd0) || f_at >= n - gone);
                f_at <= f_at - 3'(pop);
            end
            f_c2 <= (f_q && pop && f_at == 3'd0) || (f_c2 && !c2_done);
        end
    logic f_kill;
    always_ff @(posedge clk) f_kill <= kill && rst_n;
    // Any one byte of a load
    logic [2:0] f_b;
    always_ff @(posedge clk) if (!rst_n) f_b <= l_a[2:0];
    logic       f_any, f_young;
    logic [7:0] f_byte;                  // from the youngest older store that has it
    logic [2:0] f_ends;
    always_comb begin
        f_any  = c2_v && !c2.ms && c2.a == l_a && c2.be[f_b];
        f_byte = c2.data[8 * f_b +: 8];
        for (int i = 0; i < 7; i++) begin
            // Younger: the last l_skip complete stores, and an open first part
            f_ends = 3'd0;
            for (int j = i; j < 7; j++) f_ends += 3'(3'(j) < n && q[j].last);
            f_young = f_ends == 3'd0 ? l_open : f_ends <= l_skip;
            if (3'(i) < n && !f_young && !q[i].ms && q[i].a == l_a && q[i].be[f_b]) begin
                f_any  = 1'b1;
                f_byte = q[i].data[8 * f_b +: 8];
            end
        end
    end
    always_comb if (past) begin
        if (f_q) assert (f_at < n && q[f_at] == f_e);
        if (f_c2) assert (c2_v && c2 == f_e);
        assert (!(f_q && f_c2));
        if (f_kill) assert (empty);
        assert (gone <= n);
        // After a drop so many complete stores are left, and no part of one if that was asked for
        if (f_dropped) assert (f_whole == f_left);
        if (f_dropped && f_opened && n != 3'd0) assert (q[n - 3'd1].last);
        assert (st_adv == (!empty && (!c2_v || c2_done) && q[0].last));
        if (l_be[f_b] && l_all) assert (f_any && l_data[8 * f_b +: 8] == f_byte);
        if (l_be[f_b] && !l_any) assert (!f_any);
    end
    (* keep *) logic cov;
    assign cov = past && f_q && f_at == 3'd2 && l_all && l_skip == 3'd1 && c2_v;
`endif
endmodule
