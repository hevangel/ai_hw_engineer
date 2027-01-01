// LS1: twelve accesses that have not been to the cache yet, in program order (specification 9.1). The two oldest ones can go.
module k7_ls1
    import k7_pkg::*;
#(
    parameter int N = 12
) (
    input  logic          clk, rst_n,
    output logic [3:0]    free,
    input  lsd_t [2:0]    in,
    input  lsa_t [2:0]    lsa,
    input  lss_t [2:0]    lss,
    input  lsf_t          lsf,
    input  kill_t         kill,
    output logic [1:0]    v,                    // it has its address, perhaps since this clock
    output lsq_t [1:0]    out,                  // also with data that come in this clock
    input  logic [1:0]    go                    // go[1] only with go[0]
);
    lsq_t [N-1:0] q, c;                         // 0 is the oldest
    logic [N-1:0] av, ca;
    logic [3:0]   n;

    always_comb begin
        c = q; ca = av;
        for (int i = 0; i < N; i++) begin
            for (int k = 0; k < 3; k++) begin
                if (lsa[k].v && lsa[k].tag == q[i].tag) begin ca[i] = 1'b1; c[i].lin = lsa[k].lin; end
                if (lss[k].v && lss[k].tag == q[i].tag) begin c[i].sdv = 1'b1; c[i].sd = {32'd0, lss[k].data}; end
            end
            if (lsf.v && lsf.tag == q[i].tag) begin c[i].sdv = 1'b1; c[i].sd = lsf.data; end
        end
        for (int i = 0; i < 2; i++) begin
            out[i] = c[i];
            v[i]   = 4'(i) < n && ca[i] && !killed(q[i].tag, kill);
        end
        free = 4'(N) - n;
    end

    logic [1:0] gone;
    always_ff @(posedge clk) begin
        logic [3:0] at;
        at = '0;
        for (int i = 0; i < N; i++) if (4'(i) < n && !killed(q[i].tag, kill)) at = at + 4'd1;
        at = at - 4'(gone);
        for (int i = 0; i < N; i++) begin
            q[i]  <= i + 32'(gone) < N ? c[i + 32'(gone)] : c[i];
            av[i] <= i + 32'(gone) < N && ca[i + 32'(gone)];
        end
        for (int k = 0; k < 3; k++) if (in[k].v && !killed(in[k].tag, kill)) begin
            q[at]  <= '{tag: in[k].tag, ld: in[k].ld, st: in[k].st, pref: in[k].pref, own: in[k].own, hb: in[k].hb, nt: in[k].nt, io: in[k].io, lock: in[k].lock,
                        pw: in[k].pref && in[k].kind == 4'd5, wr: in[k].wr, sup: in[k].sup, d: in[k].d,
                        msz: in[k].msz, lin: '0, sdv: 1'b0, sd: '0};
            av[at] <= 1'b0;
            at = at + 4'd1;
        end
        n <= at;
        if (!rst_n) n <= '0;
    end
    assign gone = 2'(go[0]) + 2'(go[1]);
endmodule
