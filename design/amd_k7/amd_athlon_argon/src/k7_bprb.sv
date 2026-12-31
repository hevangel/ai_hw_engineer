// Probes: a queue of eight, one at a time to the L2 and then to the victim buffers, and the queue of the answers
// (specification 5.1, 5.2 and 5.4).
module k7_bprb
    import k7_pkg::*;
(
    input  logic              clk, rst_n,
    input  logic              p_v,
    input  probe_t            p,
    // The oldest probe has to wait: a buffer holds data of an earlier one, or its line is on its way
    output pline_t            line,             // of the oldest probe
    input  logic              busy,
    // L2
    output logic              sp_v,
    output logic [1:0]        sp_want,
    output logic [2:0]        sp_next,
    output pline_t            sp_line,
    input  logic              sp_done, sp_hit, sp_data,
    input  moesi_t            sp_st,
    input  logic              got_v,            // the data of the probe are in a buffer
    input  logic [2:0]        got_i,
    // Victim buffers: one has the line for memory. `done`: the probe takes effect in this clock
    input  logic              vic_v, vic_sent, vic_sh,
    input  logic [2:0]        vic_i,
    input  logic              hold,             // not in this clock
    output logic              done,
    output logic              vic_use, vic_take, vic_drop, vic_share,       // it hits there; data are wanted; no write any more; O
    // Requests for the right to write this line
    input  logic              maf_v,
    input  logic [2:0]        maf_i,
    output logic              gone,             // the line leaves the processor
    // Answers
    output logic              r_v,
    output resp_t             r,
    output logic              r_more,
    input  logic              r_take,
    output logic              idle
);
    probe_t [7:0] q;
    logic   [2:0] h, t;
    logic   [3:0] n;
    resp_t  [7:0] a;
    logic   [2:0] ah;
    logic   [3:0] an;
    logic         ask, back, hit, data, got;
    logic   [2:0] slot;
    moesi_t       st;
    probe_t       o;
    resp_t        x;
    assign o       = q[h];
    assign line    = o.line;
    assign sp_v    = ask;
    assign sp_want = o.want;
    assign sp_next = o.next;
    assign sp_line = o.line;
    assign idle    = n == '0 && an == '0;
    assign r_v     = an != '0;
    assign r       = a[ah];
    assign r_more  = an > 4'd1;

    function automatic logic [1:0] status(moesi_t s);
        return {s inside {L_M, L_O}, s inside {L_S, L_O}};
    endfunction
    logic dirty;
    always_comb begin
        done      = back && !hold && (!data || got) && !an[3];
        vic_use   = done && !hit && vic_v;
        vic_take  = vic_use && o.want != 2'd0;
        // ASSUMPTION A52. A victim that is not sent is part of the caches: clean or invalid, nobody writes it any more
        vic_drop  = vic_use && !vic_sent && o.next inside {3'd1, 3'd2, 3'd3, 3'd5};
        vic_share = vic_use && !vic_sent && o.next inside {3'd4, 3'd6};
        dirty     = hit ? st == L_M : !vic_sh;
        gone      = done && (o.next == 3'd5 || (o.next == 3'd3 && dirty));
        x         = '0;
        if (hit) begin
            x.status = status(st); x.dm = data; x.vdb = slot; x.ms = maf_v; x.maf = maf_v ? maf_i : 3'd0;
        end else if (vic_v) begin
            x.status = {1'b1, vic_sh}; x.dm = o.want != 2'd0; x.vs = vic_sent; x.vdb = vic_i;
        end else x.miss = 1'b1;
    end
    always_ff @(posedge clk) begin
        if (p_v) begin q[t] <= p; t <= t + 3'd1; end
        if (!ask && !back && n != '0 && !busy) ask <= 1'b1;
        if (sp_done) begin ask <= 1'b0; back <= 1'b1; hit <= sp_hit; data <= sp_data; st <= sp_st; end
        if (got_v) begin got <= 1'b1; slot <= got_i; end
        if (done) begin
            back <= 1'b0; got <= 1'b0;
            h <= h + 3'd1;
            a[3'(ah + an[2:0])] <= x;
        end
        n  <= n + 4'(p_v) - 4'(done);
        if (r_take) ah <= ah + 3'd1;
        an <= an + 4'(done) - 4'(r_take);
        if (!rst_n) begin ask <= 1'b0; back <= 1'b0; got <= 1'b0; h <= '0; t <= '0; n <= '0; ah <= '0; an <= '0; end
    end

`ifdef FORMAL
    // Each probe is answered once and in order: the numbers of the probe and of its answer are the same
    logic past;
    initial past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    logic [7:0] f_in, f_out;                    // probes and answers so far
    logic [7:0] f_no;                           // an arbitrary probe, and what it asked for
    probe_t     f_p;
    logic       f_has;
    logic [2:0] f_at;                           // its place
    logic       f_hit;                          // what it found, and whether it has been done
    logic       f_done;
    assign f_at = 3'(f_no);
    always_comb begin
        assume (rst_n == past);
        assume (!p_v || n != 4'd8);             // the system sends no more than eight (NB p. 148)
        assume (!sp_done || ask);
        assume (!r_take || r_v);
        assume (f_in < 8'd128);                 // the first 128 probes
    end
    always_ff @(posedge clk) begin
        if (p_v) f_in <= f_in + 8'd1;
        if (r_take) f_out <= f_out + 8'd1;
        if (p_v && f_in == f_no) begin f_p <= p; f_has <= 1'b1; end
        if (done && f_has && !f_done && 8'(f_in - 8'(n)) == f_no) begin f_done <= 1'b1; f_hit <= hit || vic_v; end
        if (!rst_n) begin f_in <= '0; f_out <= '0; f_has <= 1'b0; f_done <= 1'b0; f_no <= {5'd0, got_i}; end
    end
    always_comb if (past && rst_n) begin
        assert (n <= 4'd8 && an <= 4'd8 && !(ask && back));
        assert (3'(h + n[2:0]) == t);
        assert (h == 3'(f_in - 8'(n)) && ah == 3'(f_out));
        assert (8'(n) + 8'(an) == 8'(f_in - f_out) && f_out <= f_in);
        if (ask || back) assert (n != '0);
        assert (f_no < 8'd8);
        if (f_in > f_no) assert (f_has);
        if (!f_has) assert (!f_done);
        if (f_has && !f_done) assert (q[f_at] == f_p && 8'(f_in - 8'(n)) <= f_no && f_no < f_in);
        if (f_has && f_done) assert (8'(f_in - 8'(n)) > f_no);
        // The answer that leaves is that of this probe
        if (f_done && f_out <= f_no) assert (a[f_at].miss == !f_hit);
        if (ask && f_has && !f_done && 8'(f_in - 8'(n)) == f_no) assert ({sp_want, sp_next, sp_line} == f_p);
    end
    (* keep *) logic cov;
    assign cov = past && f_done && r_take && f_out == f_no && f_no == 8'd1 && !r.miss;
`endif
endmodule
