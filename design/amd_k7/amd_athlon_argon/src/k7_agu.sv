// Address generation unit. A segment base other than 0 costs one more clock, and the address behind it waits, too.
//
// LEA ends one clock later than the addition, too, but on a result bus.
module k7_agu
    import k7_pkg::*;
(
    input  logic             clk, rst_n,
    input  logic             v, void_,          // `a` is new; has to start again
    input  aop_t             a,
    input  logic [7:0][31:0] base,              // of the segments
    input  kill_t            kill,
    output lsa_t             lin,
    output res_t             lea
);
    logic [31:0] ea;
    logic        late, go;
    lsa_t        w;
    always_comb begin
        ea   = (a.base + (a.idx << a.scale) + a.disp) & (a.a32 ? 32'hffff_ffff : 32'h0000_ffff);
        go   = v && !void_ && !killed(a.tag, kill);
        late = go && !a.lea && (base[a.seg] != '0 || w.v);
        lin  = w;
        lin.v = w.v && !killed(w.tag, kill);
        if (!w.v) lin = '{v: go && !a.lea && !late, tag: a.tag, lin: ea};
    end
    always_ff @(posedge clk) begin
        w     <= '{v: late, tag: a.tag, lin: base[a.seg] + ea};
        lea   <= '0;
        lea.v <= go && a.lea; lea.tag <= a.tag; lea.dv <= 1'b1; lea.d <= a.d; lea.data <= ea;
        if (!rst_n) begin w.v <= 1'b0; lea.v <= 1'b0; end
    end
endmodule
