#!/usr/bin/env python3
"""Plants faults in protected mode, tasks, V86 mode and the fast system calls as planted_2.py does. usage: planted_8.py [NUMBER ...]"""
import os

import planted_2

os.environ["K6_TB"] = os.path.join(planted_2.HERE, "../../amd_k6/amd_k6/tb")
CASES, CALLS, SEG, SWITCH = "prot-cases", "prot-calls", "prot-segments", "prot-switch"
planted_2.COUNT = "150"
planted_2.FAULTS = [
    ("k7_pkg", "package k7_pkg;", "package k7_pkg;", " ".join([CASES, CALLS, SEG, SWITCH, "prot-levels prot-tasks bus-small-prot-cases"])),     # unchanged
    # The first ones were mistakes of this step
    ("k7_useq", "if (again) careful <= 1'b1;", "if (again) careful <= 1'b0;", "bus-small-prot-cases"),
    ("k7_sreg", "[S_SEL:S_SEL + 7'd7]: s.sel[w] <= wd[15:0]; ", "", CALLS),
    ("k7_useq", "if (hx_vec == 8'd8) err = '0;", "", SWITCH),
    # Descriptors
    ("k7_prot", "(!code || rw) && (conf || outer);\n            G_STACK", "(!code || rw) && outer;\n            G_STACK", SEG),
    ("k7_prot", "dpl == level && rpl == level; exc = X_SSS;", "dpl == level; exc = X_SSS;", SEG),
    ("k7_prot", "dpl == level && rpl == level; exc = X_SSS;", "dpl == level && rpl == level;", SEG),
    ("k7_prot", "dpl == cpl && rpl <= cpl", "dpl == cpl", SEG),
    ("k7_prot", "if (!conf) next = dpl;", "next = dpl;", SEG),
    ("k7_prot", "ok = code && !conf && dpl == 2'd0;", "ok = code && dpl == 2'd0;", SEG + " " + CASES),
    ("k7_prot", "4'd1, 4'd9} && outer;", "4'd1, 4'd9};", SWITCH),
    ("k7_prot", "if (tss) exc = X_TS;", "", SWITCH),
    ("k7_prot", "[4'd1:4'd5], 4'd9, 4'd11, 4'd12}", "[4'd1:4'd7], 4'd9, 4'd11, 4'd12}", SEG),
    # Accesses
    ("k7_agu", "(!a.wr || at[3:1] inside {3'b001, 3'b011})", "(!a.wr || !at[3])", SEG),
    ("k7_agu", "(!a.rd || !at[3] || at[1])", "1'b1", SEG),
    ("k7_agu", "fits = down ? ea > limit[a.seg]", "fits = down ? ea >= limit[a.seg]", SEG),
    ("k7_agu", "last <= {1'b0, top}", "1'b1", SEG),
    ("k7_agu", "!ac || a.seg >= 3'd6 ||", "!ac ||", CALLS),
    ("k7_agu", "3'((4'd1 << a.msz) - 4'd1)", "3'((4'd1 << a.msz) >> 1)", CALLS),
    ("k7_tlb", "allowed(t[p], wr[p], mode.user && !sup[p])", "allowed(t[p], wr[p], mode.user)", CASES),
    ("k7_walk", "assign user  = mode.user && !rq_sup[sel];", "assign user  = mode.user;", CASES),
    # Registers, levels
    ("k7_sreg", "if (w == 3'd1) s.cpl <= s.hsel[1:0];", "", CASES),
    ("k7_sreg", "s.attr[i][6:5] < s.cpl", "s.attr[i][6:5] <= s.cpl", SEG + " " + CASES),
    ("k7_sreg", "(s.attr[i][3:2] != 2'b11 && ", "(", SEG + " prot-levels"),
    ("k7_sreg", "if (w == 3'd6) s.limit[6] <= '0;", "", SWITCH + " " + SEG),
    ("k7_edec", "8'h30, 8'h32, 8'h35}", "8'h32, 8'h35}", CALLS),
    ("k7_useq", "iok  = !mode.pe || (!mode.vm && mode.cpl <= mode.iopl);", "iok  = !mode.pe || mode.cpl <= mode.iopl;", CASES),
    ("k7_useq", "(iret && mode.pe ? 32'h0018_0000 : 32'd0)", "32'd0", SWITCH + " " + CASES),
    ("k7_useq", "if (tss && u.op inside {I_TRPS, I_TRPF} && m.imm[4:0] == X_GPS) m.imm[4:0] = X_TS;", "", SWITCH),
    # PAE
    ("k7_walk", "rd[63:36] != '0 || rd[8:5] != '0 || rd[2:1] != '0", "rd[63:36] != '0 || rd[8:5] != '0", CALLS),
    ("k7_walk", "m_a = {4'd0, pd_a[31:5], pd_n};", "m_a = {4'd0, pd_a[31:12], 7'd0, pd_n};", CALLS),
    ("k7_sreg", "(wi == S_CR4 && s.cr0[31] && wd[5])", "1'b0", CALLS),
    # A new task cannot start again
    ("k7_useq", "if (exact) hx_eip <= new_eip;", "if (0) hx_eip <= new_eip;", SWITCH),
    ("k7_fetch", "&& !(confirm && !ret) && !exact)", "&& !(confirm && !ret))", SWITCH + " prot-tasks"),
]
if __name__ == "__main__":
    planted_2.main()
