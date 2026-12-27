# Intel 80186 Formal Plan

All formal proofs run via SymbiYosys (`sby`) under `formal/` (`bmc`, `prove`, and non-vacuous `cover` tasks) with inline `` `ifdef FORMAL `` SVA assertions/covers and standalone wrapper harnesses where multi-module state decomposition improves solver convergence.

| Harness | Target | Properties Verified | Modes |
|---|---|---|---|
| `formal/intel_80186_alu.sby` | `intel_80186_alu` | Mathematical 8/16-bit ADD/ADC/SUB/SBB/CMP/AND/OR/XOR results, `CF`/`OF`/`ZF`/`SF`/`PF`/`AF` exactness, upper flags `4'hF` | `bmc`, `prove`, `cover` |
| `formal/intel_80186_shift.sby` | `intel_80186_shift` | 5-bit count mask (`& 1Fh`), `count==0` value & flag preservation, `/6 == /4` (`SHL`) equivalence, signed/carry overflow rules | `bmc`, `prove`, `cover` |
| `formal/intel_80186_cs.sby` | `intel_80186_cs` | `UMCS` active at `FFC00h–FFFFFh` post-reset, `LMCS`/`MCS`/`PCS` activation gating, wait-state counter `0..3` & `R2` READY bypass, `EX=0` `A1/A2`, INTA suppression | `bmc`, `prove`, `cover` |
| `formal/intel_80186_timers.sby` | `intel_80186_timers` | `EN` gated strictly by `INH==1` on write, `ALT` reset=`1` on T0/T1 and `0` on T2, `RIU` cleared when `ALT=0`, sticky `MC` flag, `MAXA=0` full $2^{16}$ count wrap, non-vacuous `mc`/IRQ covers | `bmc`, `prove`, `cover` |
| `formal/intel_80186_dma.sby` | `intel_80186_dma` | `CHG/NOCHG` write gating on `ST/STOP`, `DHLTH` immediate request inhibition, priority & equal-priority alternation, `TC` stop & `INT` completion pulse | `bmc`, `prove`, `cover` |
| `formal/intel_80186_pic.sby` | `intel_80186_pic` | `IMASK` <-> `*CON.MSK` coherence, `PRIMSK` threshold filtering, `INSERV` lower-priority blocking, Master EOI clearing, Slave mode `INT3/IRQ` & vector assembly | `bmc`, `prove`, `cover` |
| `formal/intel_80186_biu.sby` | `intel_80186_biu` | Queue bounds `0..6` & `head/tail` pointer invariants, stable bus fields during `Tw`, `HLDA` bus float & `LOCK#` deferral, `S6` DMA vs CPU differentiation, abandoned-prefetch discard | `bmc`, `prove`, `cover` |
| `formal/intel_80186_eu.sby` | `intel_80186_eu` | Reset PC=`FFFF:0000`, `FLAGS[15:12]==4'hF`, stalled request stability, non-vacuous `cover` witnesses for `PUSHA`, `POPA`, `ENTER`/`LEAVE`, `BOUND` Type 5, `#UD` Type 6, `ESC` Type 7 | `bmc`, `cover` |
