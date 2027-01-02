#!/usr/bin/env python3
"""Plants faults in the floating-point unit as planted_2.py does. usage: planted_10.py [NUMBER ...]"""
import planted_2

planted_2.COUNT = "900"
R = "fpu-random-0 fpu-random-1"
planted_2.FAULTS = [
    ("k7_pkg", "package k7_pkg;", "package k7_pkg;", "fpu-latency " + R),           # unchanged
    # The first ones were mistakes of this step
    ("k7_fmul", "if (ie && !nan) r0 = FINDEF;", "if (ie) r0 = FINDEF;", R),
    ("k7_fmul", "less  = !l3_[152] && !none;", "less  = l3_[152];", R),
    ("k7_fstore", "if (!a1.hit) a1.e = FBIAS + 18'd63;", "", R),
    ("k7_fstore", "if (b.inf && !x.su) a1.r = finf(b.s);", "if (b.inf) a1.r = finf(b.s);", R),
    ("k7_fstore", "b.den && !x.su, x.su", "b.den, x.su", R + " fpu-random-2 fpu-random-3"),
    ("k7_fstore", "a1.hit && (x.su || !b.zero), cw.m", "a1.hit && !b.zero, cw.m", R),
    ("k7_pkg", "F_STSW, F_NORM, F_FIX}", "F_STSW, F_NORM}", R),
    # Stack map, renaming, retirement
    ("k7_fmap", "if (restore) map <= arch_map;", "", R),
    ("k7_fmap", "if (restore) now <= arch;", "", R),
    ("k7_fmap", "'{ind: y.ind || bare[k][1], p: y.p}", "'{ind: 1'b0, p: y.p}", R),
    ("k7_fmap", "&& mop[k].fop != F_XCH, ma:", ", ma:", "fpu-latency"),
    ("k7_fstat", "            if (!s.drop) begin", "            if (1) begin", R),
    ("k7_fstat", "own_n[k] = map_n[t.d].p;", "", R),
    ("k7_fstat", "own_n[k] = map_n[t.d].p;", "own_n[k] = map[t.d].p;", "prove ^fstat[|]"),
    ("k7_fstat", "'{ind: x.ind || top_n.emp[t.a[2:0]], p: x.p}", "'{ind: x.ind, p: x.p}", R),
    ("k7_fstat", "assign busy  = wait_ || run;", "assign busy  = 1'b0;", R),
    ("k7_pkg", "if (m.pop[1]) r.t.emp[n + 3'd1] = 1'b1;", "", R),
    ("k7_pkg", "r.so = m.push && !t.emp[n];", "r.so = m.push && !t.emp[t.top];", R),
    # Scheduler, FREG
    ("k7_fsched", "if (in[k].av && !in[k].a.ind && in[k].a.p == in[j].d) e[k].ar = 1'b0;", "", R),
    ("k7_fsched", "if ((w[p][j + 1].new_ && back[p]) ||", "if (", R),
    ("k7_fsched", "&& !(l != 3'd0 && w[p][l].v)", "", R),
    ("k7_fsched", "&& (div_busy || div_out)", "&& div_busy", R),
    ("k7_fsched", "|| killed(w[p][j + 1].tag, kill)) w_n", ") w_n", R + " fpu-random-2 fpu-random-3"),
    ("k7_fsched", "ready[in[k].d] <= 1'b0;", "ready[in[k].d] <= ready[in[k].d];", R),
    ("k7_fsched", "&& !q[i][k].out && !killed", "&& !killed", "prove ^fsched[|]"),
    ("k7_fsched", "!q[i][0].o.v && !q[i][1].o.v && !q[i][2].o.v", "!q[i][0].o.v && !q[i][1].o.v", R),
    ("k7_fsched", "assign room = count + 4'(busy) < 4'(N);", "assign room = count < 4'(N);", R),
    ("k7_fregs", "for (int n = 0; n < 3; n++) if (we[n] && wa[n] == ra[p][i])", "for (int n = 0; n < 2; n++) if (we[n] && wa[n] == ra[p][i])", R),
    ("k7_fpu", "(miss || den);", "den;", R),
    ("k7_fpu", "we[3 + n] = ld_q[n].v && !ld_miss[n] &&", "we[3 + n] = ld_q[n].v &&", R),
    # Pipes
    ("k7_fadd", "a2.y[0] = a2.y[0] ||", "a2.y[0] = a2.y[0] && ", R),
    ("k7_fadd", "a1.close = a1.sub && d <= 18'd1;", "a1.close = a1.sub && d == 18'd0;", R),
    ("k7_fadd", "fzero(cw.rc == 2'd1); out4.s", "fzero(1'b0); out4.s", R),
    ("k7_fadd", "cs.cc  = inv || nan ? 3'b111", "cs.cc  = inv ? 3'b111", R),
    ("k7_fmul", "half && rest == '0 && !last) begin", "1'b0) begin", R),
    ("k7_fmul", "k0 = 153'd1 << (8'd150 - 8'(z));", "k0 = 153'd1 << (8'd151 - 8'(z));", R),
    ("k7_fmul", "if (g[3]) dig[i] = {g != 4'hf,", "if (g[3]) dig[i] = {1'b1,", R),
    ("k7_fmul", "dec   = !guard && less && !away && cw.rc != 2'd0;", "dec   = 1'b0;", R),
    ("k7_fmul", "if (q1.u == M_BACK) low.c[0] = 1'b1;", "", R),
    ("k7_fmul", "assign busy = (v && div) || (run && open_);", "assign busy = (v && div) || run;", "fpu-latency"),
    ("k7_fest", "16'hff7d, 16'hfefd,", "16'hf77d, 16'hfefd,", R + " fpu-random-2 fpu-random-3"),
    ("k7_fprem", "{1'b0, d} && quo[0]", "{1'b0, d} && !quo[0]", R),
    ("k7_fprem", "if (part) begin se.cc = 3'b010; se.c1 = 1'b0; end", "", R),
    ("k7_fmove", "if (!mask[1]) n.s.stop = 1'b1;", "if (!mask[1]) begin n.s.stop = 1'b1; n.s.drop = 1'b1; end", R),
    ("k7_fstore", "tiny = q1.e + 18'(q1.up1) <", "tiny = q1.e <", R),
    ("k7_fstore", "if (q1.st && a2.s.drop) a2.s.nost = 1'b1;", "", R),
    ("k7_pkg", "else if (tiny && !(grid && !c.pe))", "else if (tiny && c.pe)", R),
    ("k7_pkg", "a.snan != b.snan ? a.snan :", "1'b0 ? a.snan :", R),
]
if __name__ == "__main__":
    planted_2.main()
