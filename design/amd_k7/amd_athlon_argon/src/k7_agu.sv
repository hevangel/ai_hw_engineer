// Address generation unit. A segment base other than 0 costs one more clock, and the address behind it waits, too.
//
// What lies behind the limit of its segment gets no address, but an exception (specification 8.6).
//
// LEA ends one clock later than the addition, too, but on a result bus.
module k7_agu
    import k7_pkg::*;
(
    input  logic             clk, rst_n,
    input  logic             v, void_,          // `a` is new; has to start again
    input  aop_t             a,
    input  logic [7:0][31:0] base, limit,       // of the segments; 6: none
    input  kill_t            kill,
    output lsa_t             lin,
    output res_t             lea,
    output flt_t             flt
);
    logic [31:0] ea;
    logic        late, go, fits;
    logic [32:0] last;
    lsa_t        w;
    always_comb begin
        ea   = (a.base + (a.idx << a.scale) + a.disp) & (a.a32 ? 32'hffff_ffff : 32'h0000_ffff);
        last = {1'b0, ea} + ((33'd1 << a.msz) - 33'd1);
        fits = a.lea || a.pref || a.seg == 3'd6 || last <= {1'b0, limit[a.seg]};         // ASSUMPTION A66, A76
        flt  = '{v: v && !void_ && !killed(a.tag, kill) && !fits, tag: a.tag, exc: a.seg == 3'd2 ? X_SS : X_GP};
        go   = v && !void_ && !killed(a.tag, kill) && fits;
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
