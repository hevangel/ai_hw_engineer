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
    input  logic          put_pcd, put_pwt,
    output logic          full, empty,
    // Commitment
    input  logic          st_go,           // the oldest store commits
    output logic          st_adv,          // its last part moves on now
    output logic [28:0]   front_a,
    output logic          c2_v,            // stage 2
    output logic [28:0]   c2_a,
    output logic [7:0]    c2_be,
    output logic [63:0]   c2_data,
    output logic          c2_pcd, c2_pwt,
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
    assign {c2_a, c2_be, c2_data, c2_pcd, c2_pwt} = {c2.a, c2.be, c2.data, c2.pcd, c2.pwt};

    always_comb begin
        logic [2:0] skip;
        logic       young;
        l_any  = 1'b0;
        l_all  = 1'b0;
        l_data = c2.data;
        if (c2_v && c2.a == l_a && (c2.be & l_be) != 8'd0) begin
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
                if (older[i] && q[i].a == l_a && (q[i].be & l_be) != 8'd0) begin
                    l_any  = 1'b1;
                    l_all  = (l_be & ~q[i].be) == 8'd0;
                    l_data = q[i].data;
                end
        end
    end

    always_ff @(posedge clk) begin
        if (pop) for (int i = 0; i < 6; i++) q[i] <= q[i + 1];
        if (put) q[n - 3'(pop)] <= '{put_last, put_a, put_be, put_data, put_pcd, put_pwt};
        n <= kill ? 3'd0 : n + 3'(put) - 3'(pop);
        if (pop) c2 <= q[0];
        c2_v <= pop || (c2_v && !c2_done);
        if (!rst_n) begin
            n    <= 3'd0;
            c2_v <= 1'b0;
        end
    end
endmodule
