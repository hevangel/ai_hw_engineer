#!/usr/bin/env python3
"""Plants faults in load/store unit, caches and translation as planted_2.py does. usage: planted_4.py [NUMBER ...]"""
import planted_2

planted_2.FAULTS = [
    ("k7_pkg", "package k7_pkg;", "package k7_pkg;", "timing sizes flat paging pae code l1-tables l1-real rules"),     # unchanged
    # The first ones were mistakes of this step, found by the tests or proofs that are named
    ("k7_ls2", "return !q[i].senior && !permitted(i) && killed", "return !q[i].senior && killed", "flat"),
    ("k7_ls2", "stop = w_fail || failed;", "stop = 1'b0;", "flat"),
    ("k7_ls2", " && (q[ti].pv || !split(q[ti].a));", ";", "sizes"),
    ("k7_tlb", " & (flush ? far_g[at] : 4'hf)", "", "prove tlb-2"),
    ("k7_align2", " || (op_pfx && in.npfx != 4'd14)", "", "rules"),
    # LS1, LS2
    ("k7_ls2", "l.a.msz <= s.a.msz && aligned(l.a)", "aligned(l.a)", "timing"),
    ("k7_ls2", "aligned(l.a) && aligned(s.a) && !s.a.hb", "!s.a.hb", "timing"),
    ("k7_ls2", "aligned(s.a) && !s.a.hb", "aligned(s.a)", "timing"),
    ("k7_ls2", "(!s.pv || l.page[x] == s.page[y])", "(l.page[x] == s.page[y])", "prove ls2-0"),
    ("k7_ls2", "if (m[at[i]]) on = at[i];", "if (m[i]) on = 5'(i);", "prove ls2-1"),
    ("k7_ls2", "return a.lin[11:3] + 9'd1;", "return a.lin[11:3];", "prove ls2-0"),
    ("k7_lsu", "if (f.clean) r[n].w = W_TLB;", "if (1'b0) r[n].w = W_TLB;", "paging"),
    ("k7_ls1", "lsf.v && lsf.tag == q[i].tag", "1'b0", "flat"),
    # Caches
    ("k7_dcache", "st[p] inside {L_M, L_E}", "st[p] != L_I", "prove ^dcache[|]"),
    ("k7_dcache", "if (in[1].after && !wrote[0]) wrote[1] = 1'b0;", "", "prove ^dcache[|]"),
    ("k7_dcache", "st[0] inside {L_M, L_O} ? L_O : L_S;", "L_S;", "prove ^dcache[|]"),
    ("k7_dcache", "if (in[p].or_) m = in[p].d;", "", "paging"),
    ("k7_tags", "lru[row(set[p])] <= !way[p]", "lru[row(set[p])] <= way[p]", "sizes"),
    # Translation
    ("k7_tlb", "(flush && !s[i].t.g) || flush_all", "flush || flush_all", "sizes"),
    ("k7_tlb", "(inv && big_hit(b[i], inv_lin))", "(inv && b[i].vpn == inv_lin[31:21])", "prove tlb-1"),
    ("k7_tlb", "(!w || t.w || (!mode.user && !mode.wp))", "(!w || t.w || !mode.user)", "paging"),
    ("k7_tlb", "return (t.u || !mode.user)", "return 1'b1", "prove tlb-3"),
    ("k7_lru", "n[j][i] = 1'b0;", "", "prove ^lru[|]"),
    # Code that changes
    ("k7_ls2", "if (r[p].sync) q[r[p].i].sync <= 1'b1;", "", "code"),
    ("k7_ls2", "(q[i].v && !q[i].told && q[i].a.ld && q[i].a.st && q[i].loaded && q[i].bad) ||", "", "sizes"),
    # The right of way of the oldest access (A38)
    ("k7_miss", "&& nf == F_DATA && !m[ni].move;", "&& 1'b0;", "aliases"),
    ("k7_miss", "last <= turn; end", "end", "aliases"),
    ("k7_miss", "== M_FILL)) m[rq_id[p]].col <= rq_col[p];", "== M_FILL)) ;", "aliases"),
    ("k7_miss", "(rq_move[p] ? left : rq_alone ? '0 : left & (left - 6'd1)) != '0", "left != '0", "aliases"),
    ("k7_lsu", "&& first_v && first_i == w[n].i))) used = 2'b11;", "&& 1'b0))) used = 2'b11;", "aliases"),
    ("k7_ls2", "|| cs_wait || dispute ||", "|| cs_wait ||", "aliases"),
    ("k7_lsu", "p <= p_n;", "p <= p_n[1].v && p_n[0].v ? {p_n[0], p_n[1]} : p_n;", "aliases"),
    ("k7_icu", "if (h[k].sync && !hw.atom) begin", "if (1'b0) begin", "code"),
    ("k7_icu", "trap_exc = X_SYNC; trap_eip = after(hw, 2'(k)); go = 1'b0;", "trap_exc = X_SYNC; trap_eip = after(hw, 2'(k));", "prove k7_icu-0"),
]
if __name__ == "__main__":
    planted_2.main()
