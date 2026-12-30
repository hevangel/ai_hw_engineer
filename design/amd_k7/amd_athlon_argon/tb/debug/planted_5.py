#!/usr/bin/env python3
"""Plants faults in memory types, write buffers, uncached accesses and L2 as planted_2.py does. usage: planted_5.py [NUMBER ...]"""
import planted_2

planted_2.FAULTS = [
    ("k7_pkg", "package k7_pkg;", "package k7_pkg;", "registers page combine commands check timing sizes types small"),     # unchanged
    # The first ones were mistakes of this step, found by the tests that are named
    ("k7_unc", "(st == REMOVE && m.t != T_UC) || was;", "st == REMOVE || was;", "types"),
    ("k7_miss", "i = c_last + 3'(k);", "i = 3'(k - 1);", "small"),
    ("k7_fetch", " && !(m[i].nc && m[i].stale);", ";", "types"),
    ("k7_fetch", "job <= J_REDO; jfirst <= 1'b0; jtail <= 1'b1;", "", "types"),
    ("k7_fetch", "if (once && cl_line[p][x] == once_l) drop <= 1'b1;", "", "types"),
    ("k7_l2", "(t[i].got != '0 || (sa_v && sa_id == 3'(i)))", "t[i].got != '0", "aliases"),
    # Memory types
    ("k7_mtrr", "if (uc) m = 3'd0;", "", "page"),
    ("k7_mtrr", "(t == T_WP && !rd)", "t == T_WP", "page"),
    ("k7_mtrr", "(mask[i] & part) != '0) whole", "1'b0) whole", "page"),
    ("k7_mtrr", "if (!mod_en) q[8 * i + 3 +: 2] = '0;", "", "registers"),
    ("k7_mtrr", "default: return m == 3'd0 ? T_UC : T_CD;", "default: return T_UC;", "page"),
    # Write buffers
    ("k7_wcb", "o.line == w_a[35:6] && !close", "!close", "combine"),
    ("k7_wcb", "timer <= 5'd15;", "timer <= 5'd16;", "combine"),
    ("k7_wcb", "(w_kind == B_WT && w_be[7])", "1'b0", "combine"),
    ("k7_wcb", "if ((fq | eq) == '1) begin", "if (fq == '1) begin", "commands"),
    ("k7_wcb", "own = q[2] ? 8'hf0 : 8'h0f;", "own = '1;", "commands"),
    ("k7_wcb", "(h.k != B_WT || merged)", "1'b1", "types"),
    ("k7_wcb", "if (h_v[i] && b[i].k != B_WC) strict = 1'b1;", "", "types"),
    # Uncached accesses
    ("k7_unc", "(strict ? wb_empty : !held)", "!held", "types"),
    ("k7_unc", "if (!ls_a.load) part <= ls_a.half;", "", "types"),
    ("k7_unc", "x_hold = set && (st inside {ASK, DATA, WRITE} || (st == BUFS && !held));", "x_hold = 1'b0;", "types"),
    ("k7_ls2", "(old_v && old == q[at[i]].a.tag && !stores)", "old_v", "types"),
    ("k7_ls2", "s.mem[0].t inside {T_WB, T_WT} &&", "", "types"),
    ("k7_lsu", "a_mem[n].t = T_WC;", "", "types"),
    ("k7_lsu", "&& (have || !other)", "", "types"),
    ("k7_miss", "&& !held(l)", "", "types"),
    # Types in the TLB and in the walker
    ("k7_tlb", " || s[i].t.piece)", ")", "types"),
    ("k7_walk", "t = '{page: {4'd0, lin}, u: 1'b1, w: 1'b1, d: 1'b1, g: 1'b0, big: whole", "t = '{page: {4'd0, lin}, u: 1'b1, w: 1'b1, d: 1'b1, g: 1'b0, big: 1'b1", "types"),
    # L2
    ("k7_l2", "lru[set_of(jl)] <= !hw;", "", "sizes"),
    ("k7_l2", "old = !ev[0] ? 1'b0 : !ev[1] ? 1'b1 : el;", "old = el;", "sizes"),
    ("k7_l2", "if (hit && jinv) val[hw][set_of(jl)] <= 1'b0;", "", "flat"),
    ("k7_l2", "if (jc == C_RDM) tags[hw][set_of(jl)].st <= L_M;", "", "small"),
    ("k7_l2", "if (!mr_id[3] && t[mr_id[2:0]].v) busy_set = 1'b1;", "", "small"),
    ("k7_l2", "ask(1'b1, {e[old].tag, set_of(jl)});", "told_ <= 1'b1;", "small"),
    ("k7_l2", "st <= f_vb ? FILL : VIN_LOOK;", "st <= VIN_LOOK;", "small"),
    ("k7_l2", "J_MERGE: if (hit) st <= MG_READ;", "J_MERGE: if (1'b0) st <= MG_READ;", "types"),
    ("k7_ecc", "in[i] ^ (s == H[i])", "in[i]", "check"),
]
if __name__ == "__main__":
    planted_2.main()
