// Reservation station: an arbitrary ROP is followed from entry to exit. It
// leaves in order, keeps its operands, and takes a missing operand exactly
// from the result bus that carries the producer's tag.
module k5_rs_props
    import k5_pkg::*;
#(parameter int N = 2, parameter int NP = 1) (
    input logic clk,
    input rs_t [NP-1:0] in_i,
    input res_t [4:0] res,
    input logic [15:0] kill,
    input logic [1:0] pop_i,
    input logic mark                    // follow the first ROP entering now
    , output logic cov                    // reachable state, so that the proof is not vacuous
);
    logic [2:0] t = 0;
    always_ff @(posedge clk) if (t != 7) t <= t + 3'd1;
    rs_t [NP-1:0] in, head;
    logic [1:0] pop;
    logic [2:0] cnt;
    // The dispatcher sends no more than there is room for, in order; units
    // take only valid ROPs from the head.
    always_comb begin
        in = in_i;
        for (int k = 0; k < NP; k++) in[k].v = t > 1 && in_i[k].v && 32'(cnt) + k < N && (k == 0 || in_i[0].v);
        pop = 0;
        for (int k = 0; k < NP; k++) if (head[k].v && 32'(pop_i) > k && 32'(pop) == k) pop = 2'(k + 1);
    end
    k5_rs #(.N(N), .NP(NP)) dut (.clk, .rst_n(t > 1), .in, .res, .kill, .pop, .head, .cnt);
    logic on = 0;
    rs_t w;                             // what the followed ROP must look like
    logic [2:0] pos = 0;                // entries in front of it
    logic hita; logic [40:0] vala;
    always_comb begin
        hita = 0; vala = w.a;
        for (int k = 0; k < 5; k++) if (res[k].v && res[k].tag == w.at) begin hita = 1; vala = res[k].d; end
    end
    logic [2:0] front, gone;
    always_comb begin
        front = 0; gone = 0;
        for (int k = 0; k < N; k++) if (dut.e[k].v && 3'(k) < pos && 3'(k) >= 3'(pop) && !kill[dut.e[k].tag]) front = front + 3'd1;
        for (int k = 0; k < N; k++) if (dut.e[k].v && !kill[dut.e[k].tag] && 3'(k) >= 3'(pop)) gone = gone + 3'd1;
    end
    always_ff @(posedge clk) begin
        // Results of one clock have different tags.
        assume (!(res[0].v && res[1].v && res[0].tag == res[1].tag)); assume (!(res[0].v && res[2].v && res[0].tag == res[2].tag)); assume (!(res[0].v && res[3].v && res[0].tag == res[3].tag));
        assume (!(res[0].v && res[4].v && res[0].tag == res[4].tag)); assume (!(res[1].v && res[2].v && res[1].tag == res[2].tag)); assume (!(res[1].v && res[3].v && res[1].tag == res[3].tag));
        assume (!(res[1].v && res[4].v && res[1].tag == res[4].tag)); assume (!(res[2].v && res[3].v && res[2].tag == res[3].tag)); assume (!(res[2].v && res[4].v && res[2].tag == res[4].tag));
        assume (!(res[3].v && res[4].v && res[3].tag == res[4].tag));
        if (t <= 1) on <= 0;
        else if (!on) begin
            if (mark && in[0].v && !kill[in[0].tag]) begin on <= 1; w <= in[0]; pos <= gone; end
        end else begin
            assert (pos < 3'(N) && dut.e[pos[$clog2(N)-1:0]].v);
            assert (dut.e[pos[$clog2(N)-1:0]].tag == w.tag && dut.e[pos[$clog2(N)-1:0]].r == w.r);
            assert (dut.e[pos[$clog2(N)-1:0]].ar == w.ar);
            if (w.ar) assert (dut.e[pos[$clog2(N)-1:0]].a == w.a);
            if (!w.ar && hita) begin w.ar <= 1; w.a <= vala; end
            if (3'(pop) > pos || kill[w.tag]) on <= 0;
            pos <= front;
        end
        assert (32'(cnt) <= N);
    end
    assign cov = on && w.ar && pos == 3'(N - 1);
endmodule
