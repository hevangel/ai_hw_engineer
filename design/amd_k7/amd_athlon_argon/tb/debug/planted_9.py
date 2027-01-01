#!/usr/bin/env python3
"""Plants faults in interrupts, debugging, SMM, MSRs, counters, machine check, WBINVD and LOCK as planted_2.py does. usage: planted_9.py [NUMBER ...]"""
import os

import planted_2

os.environ["K6_TB"] = os.path.join(planted_2.HERE, "../../amd_k6/amd_k6/tb")
planted_2.COUNT = "150"
planted_2.FAULTS = [
    ("k7_pkg", "package k7_pkg;", "package k7_pkg;", "ev-* bus-ev-lock.* rm-steps"),            # unchanged
    # The first ones were mistakes of this step
    ("k7.uc", "RSM2:   wrf.d/ozc T11 | and.d T7, T11, #K | or.d T7, T7, #2 ; k=0x3f7700", "RSM2:   wrf.d/ozc T11 | and.d T7, T11, #K | or.d T7, T7, #2 ; k=0x3f7300", "ev-rsm.*"),
    ("k7_event", "was_halted <= rehalt || (", "was_halted <= (", "ev-hlt.*"),
    ("k7_event", "            rehalt <= 1'b0;      ", "            if (ev == X_HALT) rehalt <= 1'b0;      ", "ev-hlt.*"),
    ("k7_lsu", "if (lk_end || lk_sleep || (kill", "if (lk_end || (kill", "bus-ev-lock.*"),
    ("k7_ls2", "!awake[at[i]] && !stores) lk_sleep", "!awake[at[i]]) lk_sleep", "bus-ev-lock.*"),
    # Events
    ("k7_event", "else if (p.intr && if_)", "else if (p.intr)", "ev-intr.*"),
    ("k7_event", "if (ret_mark.iret) nmi_off <= 1'b0;", "", "ev-nmi.*"),
    ("k7_event", "nmi_off <= nmi_was;", "nmi_off <= 1'b0;", "ev-nmi.* ev-smm.*"),
    ("k7_event", "sh_ss  <= ret_mark.ss;", "sh_ss  <= 1'b0;", "ev-intr.* ev-nmi.* ev-debug.*"),
    ("k7_event", "sh_sti <= ret_mark.sti && !if_;", "sh_sti <= 1'b0;", "ev-intr.*"),
    ("k7_event", "else if (init && !smm)", "else if (init)", "ev-init.*"),
    ("k7_event", "if (p.nmi  && !q.nmi)", "if (p.nmi  && !q.nmi && !nmi_off)", "prove ^event[|]"),
    ("k7_event", "stop_ = stopped && p.stpclk;", "stop_ = 1'b0;", "ev-stpclk.* ev-hlt.*"),
    # Debugging
    ("k7_event", "if (tf_q && !ret_start && !ret_mark.swint) bs", "if (tf_q && !ret_start) bs", "ev-debug.* rm-steps"),
    ("k7_event", "!= '0 && !rf && !sh_ss", "!= '0 && !sh_ss", "ev-debug.*"),
    ("k7_event", "held <= data ? {bt, bs, met} | held : '0;", "held <= '0;", "ev-debug.* ev-smm.*"),
    ("k7_event", "if (sent_back && !xc_v) again_q <= 1'b1;", "", "prove ^event[|]"),
    ("k7_debug", "default: more[i] = 3'd3;", "default: more[i] = 3'd1;", "prove ^debug[|]"),
    ("k7_debug", "|| e < (32'd1 << a[p].msz)", "", "ev-debug.*"),
    ("k7_debug", "2'd2 && de :", "2'd2 :", "ev-debug.*"),
    # SMM
    ("k7_smm", "eip <= now;", "eip <= '0;", "ev-io-trap.*"),
    ("k7_smm", "assign drop  = mode && wd[2];", "assign drop  = 1'b0;", "ev-debug.io.smi*"),
    # Registers, machine check, flushes
    ("k7_msr", "bad = v[63:3] != '0;", "", "ev-msr.*"),
    ("k7_msr", "if (rv && ri == S_TSCL) high", "if (ri == S_TSCH) high", "ev-tsc.carry"),
    ("k7_msr", "if (!lg.val || (two && !lg.uc))", "if (!lg.val || two)", "prove ^msr[|]"),
    ("k7_msr", "assign mc_dead = !mce || status[2];", "assign mc_dead = !mce;", "ev-mc.*"),
    ("k7_msr", "two && ctl[sys] && banks[2]", "two && ctl[sys]", "ev-mc.*"),
    ("k7_msr", "begin all_v <= 1'b1; all_drop <= 1'b1; end", "begin all_v <= 1'b1; all_drop <= 1'b0; end", "ev-invd.*"),
    ("k7.uc", "CPU1:   mov.d AX, #K | mov.d BX, #0 | mov.d CX, #0 ; k=0x612", "CPU1:   mov.d AX, #K | mov.d BX, #0 | mov.d CX, #0 ; k=0x611", "ev-cpuid.*"),
    ("k7_perf", "(cpl == 2'd0 ? sel[i].os : sel[i].usr)", "1'b1", "ev-perf.*"),
    ("k7_perf", ">= sel[i].mask) != sel[i].inv", ">= sel[i].mask)", "ev-perf.*"),
    ("k7_perf", "4'(on[i] && !was[i])", "4'(on[i])", "ev-perf.*"),
    ("k7_perf", "4'(c.ret_n) + 4'(c.exc) + 4'(c.sync)", "4'(c.ret_n)", "ev-perf.*"),
    # LOCK
    ("k7_lsu", "keep = lock_q || soon_q;", "keep = 1'b0;", "bus-ev-lock.*"),
    ("k7_lsu", "if (d[n].o.t.lock && wb[n]) miss[n] = !d[n].able;", "if (0) miss[n] = 1'b0;", "bus-ev-lock.*"),
    ("k7_align2", "if (!out.two && out.op inside {8'h86, 8'h87}) out.lock = 1'b1;", "", "bus-ev-lock.*"),
    ("k7.uc", "resume.d T6 ; end", "jmpf.d T6 ; end", "ev-rsm.eip-10000"),
    ("k7_biu", "pw_ready = w_mid || (!say_q &&", "pw_ready = !say_q && (w_mid ||", "prove ^biu-2[|]"),
    ("k7_biu", "!(out && !wrb[wh].view", "!(1'b0 && !wrb[wh].view", "bus-ev-wbinvd.l2-last bus-ev-wbinvd.no-l2-last"),
    ("k7_miss", "probe_ok = pb_v && !keep && ", "probe_ok = pb_v && ", "prove ^miss[|]"),
    ("k7_miss", "if (full != '0 && !vc[3] && !keep) begin", "if (full != '0 && !vc[3]) begin", "prove ^miss[|]"),
]
if __name__ == "__main__":
    planted_2.main()
