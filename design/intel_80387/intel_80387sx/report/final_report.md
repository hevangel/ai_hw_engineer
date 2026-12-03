# Report: Intel 80387SX profile

## Summary

The 80387SX is built as `src/intel_80387sx.sv`. It is the 387DX's architectural part (`intel_80387_cpi` around the shared x87 controller), reused unchanged, behind a 16-bit 386SX coprocessor bus interface. That interface decodes NPS1#, NPS2, CMD0#, ADS#, W/R# and READY#, drives READYO# and D15–D0, and pairs 16-bit halves into doublewords (P4).

It is verified in the 386 lockstep bench, where the 386SX bus unit drives it from the pins. No bench shortcut forwards coprocessor transactions. Each instruction is compared against Bochs 2.8, including the full FPU state.

| Scenario (386 report) | Software | Instructions | Mismatches | 80387SX bus cycles |
| --- | --- | --- | --- | --- |
| `fpu-sx-skip` | FPUTEST, FPUENV (FSTENV/FSAVE in all four formats), Lua 5.4 under CWSDPMI | 63,887,552 | **0** | 310,940 |
| `mf-sx-skip` | MFTEST: unmasked exceptions, ERROR# wired, CR0.NE = 1 (Bochs at CPU level 4) | 2,150,960 | **0** | 101 |
| `debug-sx-skip` | DRTEST, PMDBG, V86DBG, PMPATHS, DEBUG.COM (ESC/WAIT only) | 14,557,777 | **0** | 26 |

`scripts/run_lint.sh` passes (Verilator `-Wall`).

## Defects found

- **386SX: A23 not driven for coprocessor cycles.** The first run with the 387SX on the pins saw no coprocessor cycles. The 386SX bus unit now drives A23 high for I/O addresses with A31 set (8000F8h). Earlier SX FPU runs passed only because the bench forwarded core transactions to the 80387. See [failure note](../../../../failure_notes/2026-11-30-i386sx-coprocessor-a23.md).
- **387SX: cycle tracking one clock late.** The model entered T1 after sampling ADS#, but the state after that clock edge is already T2. Every zero-wait-state memory cycle therefore left it one cycle behind. It then asserted READYO# in another device's cycle and lost the FLDCW operand transfer. Found by the #MF scenario with a cycle-level debug print (`NPXSXDBG=n`). Fixed before any results were recorded; the model itself was not yet published.
- **Halt and shutdown cycle encoding** on both 386 bus units was corrected in the same review (byte address 2 and 0).

## Limits

- **P4 (half pairing by order):** this assumption is the model's, not the datasheet's. It holds only because the SX bus unit always moves the low word first.
- **P5 (READYO# timing):** READYO# is asserted in the first T2, with no wait states. The 387SX's real READYO# timing, STEN and the PEREQ/BUSY# delays are not modelled.
- **Electrical behaviour:** no electrical, timing or package checks. There is no standalone 387SX bench; all evidence comes through the 386SX.
- **Shared architecture:** the numerical evidence for the shared architecture is in the [387DX report](../../intel_80387dx/report/final_report.md).
