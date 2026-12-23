// Reservation station: a FIFO of N ROPs that collects operands from the five
// result buses (TRM 18524C sec. 2.2.3). Up to NP ROPs enter and leave per
// clock, in program order.
module k5_rs
    import k5_pkg::*;
#(parameter int N = 2, parameter int NP = 1) (
    input  logic                clk, rst_n,
    input  rs_t [NP-1:0]        in,         // in[1] only together with in[0]
    input  res_t [4:0]          res,
    input  logic [15:0]         kill,       // ROB entries cancelled by a flush
    input  logic [1:0]          pop,
    output rs_t [NP-1:0]        head,
    output logic [2:0]          cnt
);
    rs_t [N-1:0] e;
    logic [N-1:0] live;
    always_comb for (int i = 0; i < N; i++) live[i] = e[i].v && !kill[e[i].tag];
    function automatic rs_t snoop(input rs_t x, input res_t [4:0] rb);
        snoop = x;
        snoop.ac = x.ar; snoop.bc = x.br;
        for (int k = 0; k < 5; k++) if (rb[k].v) begin
            if (!x.ar && x.at == rb[k].tag) begin snoop.a = rb[k].d; snoop.ar = 1; snoop.ac = rb[k].fp; end
            if (!x.br && x.bt == rb[k].tag) begin snoop.b = rb[k].d; snoop.br = 1; snoop.bc = rb[k].fp; end
            if (!x.fr && x.ft == rb[k].tag) begin snoop.f = rb[k].f; snoop.fr = 1; end
        end
    endfunction
    always_ff @(posedge clk) begin
        rs_t [N-1:0] x;
        logic [2:0] n;
        x = '0; n = 0;
        for (int i = 0; i < N; i++) if (live[i] && 3'(i) >= 3'(pop)) begin x[n[$clog2(N)-1:0]] = snoop(e[i], res); n = n + 1; end
        for (int i = 0; i < NP; i++) if (in[i].v && !kill[in[i].tag]) begin x[n[$clog2(N)-1:0]] = in[i]; n = n + 1; end
        e <= x;
        if (!rst_n) for (int i = 0; i < N; i++) e[i].v <= 0;
    end
    assign head = e[NP-1:0];
    always_comb begin
        cnt = 0;
        for (int i = 0; i < N; i++) cnt = cnt + 3'(e[i].v);
    end
endmodule
