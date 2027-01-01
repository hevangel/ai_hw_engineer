// Address generation unit. A segment base other than 0 costs one more clock, and the address behind it waits, too.
//
// What lies behind the limit of its segment, or what the segment does not allow, gets no address, but an exception (specification 8.6, 8.10).
//
// LEA ends one clock later than the addition, too, but on a result bus.
module k7_agu
    import k7_pkg::*;
(
    input  logic             clk, rst_n,
    input  logic             v, void_,          // `a` is new; has to start again
    input  aop_t             a,
    input  logic [7:0][31:0] base, limit,       // of the segments; 6: none
    input  logic [7:0][15:0] attr,
    input  logic             pe, ac,            // protected mode, also V86; alignment counts
    input  kill_t            kill,
    output lsa_t             lin,
    output dacc_t             acc,               // the same, for the breakpoints
    output res_t             lea,
    output flt_t             flt
);
    logic [31:0] ea, top;
    logic        late, go, fits, down, may, even;
    logic [32:0] last;
    logic [15:0] at;
    exc_t        exc;
    lsa_t        w;
    dacc_t        k;
    always_comb begin
        at   = attr[a.seg];
        ea   = (a.base + (a.idx << a.scale) + a.disp) & (a.a32 ? 32'hffff_ffff : 32'h0000_ffff);
        last = {1'b0, ea} + ((33'd1 << a.msz) - 33'd1);
        down = pe && at[3:2] == 2'b01;                                                  // expands downwards
        top  = at[14] ? 32'hffff_ffff : 32'h0000_ffff;
        fits = down ? ea > limit[a.seg] && last <= {1'b0, top} : last <= {1'b0, limit[a.seg]};
        // Bits: 7 present, 3 code, 1 readable code or writable data
        may  = !pe || (at[7] && (!a.wr || at[3:1] inside {3'b001, 3'b011}) && (!a.rd || !at[3] || at[1]));
        // ASSUMPTION A80
        even = !ac || a.seg >= 3'd6 || (ea[2:0] & 3'((4'd1 << a.msz) - 4'd1)) == '0;
        // ASSUMPTION A66, A76: prefetches
        exc  = X_NONE;
        if (!a.lea && !a.pref && a.seg != 3'd6) begin
            if (!fits || !may) exc = a.seg inside {3'd2, 3'd7} ? X_SS : X_GP;
            else if (!even) exc = X_AC;
        end
        flt  = '{v: v && !void_ && !killed(a.tag, kill) && exc != X_NONE, tag: a.tag, exc: exc};
        go   = v && !void_ && !killed(a.tag, kill) && exc == X_NONE;
        late = go && !a.lea && (base[a.seg] != '0 || w.v);
        lin  = w;
        lin.v = w.v && !killed(w.tag, kill);
        acc = k; acc.v = lin.v; acc.lin = lin.lin;
        if (!w.v) begin acc = '{v: go && !a.lea && !late && !a.pref, rd: a.rd, wr: a.wr, io: a.io, seg: a.seg, msz: a.msz, lin: ea}; end
        else acc.v = lin.v && k.v;
        if (!w.v) lin = '{v: go && !a.lea && !late, tag: a.tag, lin: ea};
    end
    always_ff @(posedge clk) begin
        w     <= '{v: late, tag: a.tag, lin: base[a.seg] + ea};
        k     <= '{v: !a.pref, rd: a.rd, wr: a.wr, io: a.io, seg: a.seg, msz: a.msz, lin: '0};
        lea   <= '0;
        lea.v <= go && a.lea; lea.tag <= a.tag; lea.dv <= 1'b1; lea.d <= a.d; lea.data <= ea;
        if (!rst_n) begin w.v <= 1'b0; lea.v <= 1'b0; end
    end
endmodule
