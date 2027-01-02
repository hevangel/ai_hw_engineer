// Operations of two clocks that every pipe of the floating-point unit has: moves, loaded numbers, signs, and those that only change the stack
// (specification 13.5). FEXE1 works, FEXE2 is a register.
module k7_fmove
    import k7_pkg::*;
(
    input  logic       clk, rst_n,
    input  logic       v,                       // in FEXE1
    input  fx_t        x,
    input  logic [5:0] mask,
    input  kill_t      kill,
    output fout_t      out                      // in FEXE2
);
    logic  mine;
    fnum_t b;
    fout_t n, q;
    always_comb begin
        mine = x.fop inside {F_ABS, F_CHS, F_LD, F_MOV, F_XCH, F_FREE, F_INC, F_DEC, F_NOP, F_TMP, F_LDCW, F_CLEX, F_INIT};
        b = fnum(x.b);
        n = '{v: v && mine && !killed(x.tag, kill), own: 1'b0, dv: x.dv, tag: x.tag, d: x.d, r: x.b, s: '0};
        if (x.fop == F_TMP || x.fop == F_MOV) n.r = x.b;
        if (x.fop == F_LD) begin
            if (b.nan) n.r = fquiet(b);
            else if (x.b.k == K_DEN) n.r.k = K_NUM;
        end
        if (x.fop == F_ABS || x.fop == F_CHS) begin
            // Bits of an MMX register become a number with a sign of its own
            if (x.b.k == K_RAW) n.r = '{k: b.bad ? K_BAD : b.inf ? K_INF : K_NAN, s: 1'b1, e: b.bad ? 18'h7fff : '1, m: x.b.m};
            n.r.s = x.fop == F_CHS && !n.r.s;
        end
        if (x.su || x.so) n.r = FINDEF;
        if (!(x.fop inside {F_NOP, F_TMP, F_LDCW, F_CLEX, F_INIT})) begin
            n.s = fst_pre(x.su || x.so, x.so && !x.su, 1'b0, 1'b0, x.su || x.so || (x.fop == F_LD && b.snan), mask);
            // A denormal operand that is loaded is loaded even if the exception is not masked
            if (x.fop == F_LD && x.b.k == K_DEN && !x.so) begin n.s.f[1] = 1'b1; if (!mask[1]) n.s.stop = 1'b1; end
        end
    end
    always_ff @(posedge clk) begin
        q <= n;
        if (!rst_n) q.v <= 1'b0;
    end
    always_comb begin
        out = q;
        out.v = q.v && !killed(q.tag, kill);
    end
endmodule
