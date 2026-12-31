#!/usr/bin/env python3
"""Plants faults in the microcode, its sequencer and its units as planted_2.py does. usage: planted_7.py [NUMBER ...]"""
import planted_2

REAL = "rm-rules rm-mixed rm-vector rm-strings rm-faults rm-ports"
planted_2.COUNT = "150"
planted_2.FAULTS = [
    ("k7_pkg", "package k7_pkg;", "package k7_pkg;", REAL + " rm-speed latency"),        # unchanged
    # The first ones were mistakes of this step
    ("k7_fetch", "if (real_) ch = '0;", "", "rm-rules"),
    ("k7_icu", "2'(ret_end && !hw.start &&", "2'(ret_end &&", "rm-rules"),
    ("k7_sreg", "wd & 32'hffff_23ff | 32'h0000_0400", "wd", "rm-rules"),
    ("k7_sreg", "wd & 32'h0000_e00f | 32'hffff_0ff0", "wd", "rm-rules"),
    ("k7_agu", "a.lea || a.pref ||", "a.lea ||", "rm-rules"),
    # Sequencer
    ("k7_useq", "C_NEXT:  return i.eip[0] + 32'(i.len[0]);", "C_NEXT:  return i.eip[0];", "rm-rules"),
    ("k7_useq", "C_PS:    return 32'd1 << (wide ? 2'd2 : 2'd1);", "C_PS:    return 32'd2;", "rm-vector"),
    ("k7_useq", "C_LOG:   return 32'(o.sz);", "C_LOG:   return 32'd1;", "rm-strings"),
    ("k7_useq", "Z_A:     return o.a32 ? 2'd2 : 2'd1;", "Z_A:     return 2'd1;", "rm-strings"),
    ("k7_useq", "Z_S:     return mode.ss32 ? 2'd2 : 2'd1;", "Z_S:     return 2'd2;", "rm-vector"),
    ("k7_useq", "(opc[0] ? 3'd3 : 3'd0)", "3'd3", "rm-vector"),
    ("k7_useq", "if (w.c.q == Q_COUNT) ctr <= seq_d;", "if (w.c.q == Q_COUNT) ctr <= seq_d & 32'hff;", "rm-rules"),
    ("k7_useq", "hx && ((serious(hx_vec) && serious(vec)) ||", "((serious(hx_vec) && serious(vec)) ||", "rm-faults"),
    ("k7_useq", "X_SS:            return 8'd12;", "X_SS:            return 8'd13;", "rm-faults"),
    ("k7_useq", "X_BR:            return 8'd5;", "X_BR:            return 8'd13;", "rm-rules"),
    ("k7_useq", "N_SLOW:  yes = element;", "N_SLOW:  yes = 1'b0;", "rm-faults"),
    ("k7_useq", "shutdown <= dead;", "shutdown <= 1'b0;", "rm-rules"),
    # Retirement of a whole instruction
    ("k7_icu", "if (hw.atom && !go) ret = '0;", "", "prove ^k7_icu-1[|]"),
    ("k7_icu", "if (hw.atom && !go) ret = '0;", "", "rm-faults"),
    ("k7_icu", "if (ret_v) late <= go && hw.mid && sync;", "", "prove ^k7_icu-2[|]"),
    ("k7_int", "&& !(info.drain && !ls_quiet) ", "", "rm-vector"),
    # Divider
    ("k7_idiv", "over <= mag[63:32] >= den;", "over <= mag[63:32] > den;", "rm-vector"),
    ("k7_idiv", "neg_r <= s_n;", "neg_r <= s_n != s_d;", "rm-vector"),
    ("k7_idiv", "(neg_q ? q > sign : q >= sign)", "(q >= sign)", "rm-vector"),
    ("k7_idiv", "n == w + (sg ? 6'd7 : 6'd5)", "n == w + 6'd7", "latency"),
    # Operations of the ALUs
    ("k7_ieu", "bcd_c = bcd_c || t[8];", "", "rm-rules"),
    ("k7_ieu", "r = (a + (b << x.imm[1:0])) & mask;", "r = a + (b << x.imm[1:0]);", "rm-strings"),
    ("k7_ieu", "r = b[10] ? 32'hffff_ffff : 32'd1;", "r = 32'd1;", "rm-strings"),
    ("k7_ieu", "goal > cs_limit &&", "1'b0 &&", "rm-rules"),
    # Segments, limits, entry points
    ("k7_agu", "a.lea || a.pref || a.seg == 3'd6 || last <=", "a.lea || a.pref || a.seg == 3'd6 || last <= 33'd1 +", "rm-faults"),
    ("k7_sreg", "[S_BASE:S_BASE + 6'd7]: s.base[wi[2:0]]  <= wd;", "[S_BASE:S_BASE + 6'd7]: s.base[wi[2:0]]  <= wd & 32'h0007_ffff;", "rm-mixed"),
    ("k7_sreg", "S_IDTL: s.idt_limit <= wd[15:0];", "", "rm-rules"),
]
if __name__ == "__main__":
    planted_2.main()
