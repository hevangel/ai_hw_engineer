#!/usr/bin/env python3
"""Plants faults in the integer core as planted_2.py does in the decoders. usage: planted_3.py [NUMBER ...]"""
import planted_2

planted_2.FAULTS = [
    ("k7_pkg", "package k7_pkg;", "package k7_pkg;", "tables latency throughput random misses faults real"),    # unchanged
    ("k7_idec", "if (wr[j] && wd[j] == rd[k][i]) begin", "if (1'b0) begin", "random"),
    ("k7_idec", "if (w[g]) begin e.f.pend[g]", "if (1'b0) begin e.f.pend[g]", "random"),
    ("k7_idec", "e.sz = m.a32 ? 2'd2 : 2'd1; e.dv = 1'b1;", "e.sz = 2'd2; e.dv = 1'b1;", "real"),
    ("k7_ffile", "ff[res[i].d].pend && ff[res[i].d].tag == res[i].tag", "ff[res[i].d].pend", "random"),
    ("k7_ffile", "ff[res[i].d].pend && ff[res[i].d].tag == res[i].tag", "ff[res[i].d].pend", "prove k7_ffile-[02]"),
    ("k7_ffile", "ff_f.pend <= '0; ff_f.val <= arch_f;", "ff_f.pend <= '0;", "random"),
    ("k7_icu", "(kill.v && kill.tag.line == head)", "1'b0", "prove k7_icu-0"),
    ("k7_icu", "if (2'(k) > kill.tag.place) rob", "if (2'(k) >= kill.tag.place) rob", "random"),
    ("k7_icu", "way[kill.tag.line].target <= kill_eip;", "", "random"),
    ("k7_icu", "trap = 1'b1; trap_exc = h[k].exc; trap_eip = hw.eip[k];", "trap = 1'b1; trap_exc = h[k].exc; trap_eip = hw.eip[0];", "faults"),
    ("k7_icu", "if (!rob[res[i].tag.line][res[i].tag.place].st) rob", "rob", "misses"),
    ("k7_icu", "end else if (h[k].wx || h[k].wm) go = 1'b0;", "end else if (h[k].wx) go = 1'b0;", "misses"),
    ("k7_isched", "older[i] <= older[i] & ~slot;", "older[i] <= older[i];", "prove k7_isched-0"),
    ("k7_isched", "nx = (tx & ~gx) | (x_void ? px : '0);", "nx = tx & ~gx;", "misses"),
    ("k7_isched", "got[i][o] = 1'b1; kept[i][o] = res[b].data;", "got[i][o] = 1'b1; kept[i][o] = res[b].data; if (b == 7) got[i][o] = 1'b0;",
     "prove k7_isched-0"),
    ("k7_isched", "gs = gx != '0 && x.st ? '0 : oldest(rs, older);", "gs = oldest(rs, older);", "misses"),
    ("k7_isched", "(x.bh = e.bh && !e.mb && !e.bi)"[1:-1], "x.bh = e.bh && !e.mb", "random"),
    ("k7_isched", "else bus = !taken[1];", "else bus = 1'b1;", "random"),
    ("k7_isched", "p[i] = r[i] && (r & o[i]) == '0;", "p[i] = r[i] && (r & (set_t'(1) << i) - 1'b1) == '0;", "prove k7_isched-1"),
    ("k7_ieu", "keep = n == 5'd0; end\n            I_SHL", "end\n            I_SHL", "random"),
    ("k7_ieu", "if (x.sz == 2'd0 && step == 3'd4) s = 6'd7;", "", "random"),
    ("k7_ieu", "else if (x.sz != 2'd2) goal = goal & 32'h0000_ffff;", "", "real"),
    ("k7_agu", "(base[a.seg] != '0 || w.v)", "(base[a.seg] != '0)", "real"),
    ("k7_agu", "(base[a.seg] != '0 || w.v)", "1'b1", "tables"),
    ("k7_imul", "low  = {last.dv ? last.old[31:16] : last.old2[31:16], last.prod[15:0]};", "low  = {last.old[31:16], last.prod[15:0]};", "random"),
    ("k7_imul", "m3.v <= m2.v && !killed(m2.tag, kill);", "m3.v <= m2.v;", "misses"),
    ("k7_int", "ld_q[i].v <= ldr[i].v && !killed(ldr[i].tag, kill);", "ld_q[i].v <= ldr[i].v;", "misses"),
    ("k7_int", "(!w_v || age(x_q[p].tag, head) < age(w_tag, head))", "!w_v", "random"),
]
if __name__ == "__main__":
    planted_2.main()
