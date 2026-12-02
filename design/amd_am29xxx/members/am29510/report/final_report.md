# Am29510 verification report

## Result

All verification gates pass. The member is complete and awaiting
review.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 scripts/generate_oracle.py --check-table` | PASS — all operand modes (TC and unsigned, ±1, the −2^15 × −2^15 case, max-unsigned), the 35-bit extension, RND with the 2^15 carry, all four accumulator functions (LOAD/ADD/SUBTRACT/PRELOAD), the preload gating, and the CLKX\|CLKY OR-gate control-register subtlety match the model |
| Vector generation | `python3 scripts/generate_oracle.py` | 4,132 vectors; every row independently verified against exact Python integer arithmetic (pre-edge and post-edge views) |
| Lint | `verilator --lint-only -Wall --top-module amd_am29510` | PASS |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — 4,132 clock-state vectors, 15,726 checks, 0 failures |
| Formal bmc | `sby -f formal/amd_am29510.sby bmc` (depth 12, smtbmc z3, clk2fflogic) | PASS |
| Formal prove | `sby -f formal/amd_am29510.sby prove` (smtbmc z3, k-induction) | PASS |
| Formal cover | `sby -f formal/amd_am29510.sby cover` | PASS — all class reachability cover points hit |
| Synthesis | `sh scripts/run_synth.sh` (yosys `check -assert`, `-noabc`) | PASS — `3,020 cells` (`71 flops`: `35 $_DFFE_PP_` + `36 $_DFF_P_`), Yosys 0.71 (`0.34s`) |

## What is verified

- The exact 32-bit product for both operand modes (TC × TC and
  unsigned × unsigned) with the registered TC control, and the 35-bit
  zero-fill (TC=0) / sign-extension (TC=1) path.
- Rounding: the registered RND adds a 2^15-weight bit to the extended
  product (the LSP MSB), rounding the MSP toward the full product.
- The accumulator functions per AMD Publication # `03563B` (pp. 7-28,
  7-29): LOAD (PREL=0, ACC=0), ADD (PREL=0, ACC=1, SUB=0), SUBTRACT
  (PREL=0, ACC=1, SUB=1 -> `product − accumulator`), and PRELOAD
  (PREL=1) — committed at the rising CLKp edge, with the accumulator
  sampling the PRE-EDGE control bits (a same-edge control-register
  commit does not affect the accumulator operation).
- The preload path: per-section capture gated by the respective
  LEx/OEx pin HIGH during PREL (Preload Function Table PL rows).
- The control register's CLKX\|CLKY OR-gate capture (including the
  negative case: a CLKY rise while CLKX is held HIGH captures
  nothing).
- Ports: the dual-function LEx/OEx pins (active-LOW output enables
  when PREL=0, active-HIGH preload enables when PREL=1) on all three
  sections.
- Formal: the commit contract as a structural shadow (same
  clock/enable-to-D structure, initial-state alignment assume,
  independently recomputed D expressions), register equality asserted
  continuously; the accumulator arithmetic contract asserted against
  the recomputed reference; cover reaches both operand modes,
  rounding, every accumulator function, preload, and the enable
  combos.

## Known limits

- The three-state pads are external to the model (series pad-split
  convention).
- No AC timing; cycle-accurate at the three clock interfaces.
- Power-up state modeled as all-zero (no reset pin; ledger).
- Synthesis uses `-noabc` (abc mapping of the multiplier array does
  not converge in practical time); the gate is the structural
  `check -assert` on generic cells.
- The P-port input values seen by the preload capture are the
  vector's pad fields; vectors that drive the ports in normal-output
  mode set the pad fields to the expected driven value (wired-back
  convention, ledger).
- ACC LOW with SUB HIGH is undefined in second-source tables; the
  random sweep still drives it (the LOAD-when-ACC-LOW decoding is
  applied), and the directed vectors stay within the defined space.

## Notes for reviewers

- Primary functional provenance is AMD's full `Am29510/L510` datasheet
  (Publication # `03563B`, *1985 Bipolar Microprocessor Logic and
  Interface Data Book*, pp. 7-26..7-32), cross-checked against TRW
  `TMC2010/TDC1010` and IDT `IDT7210L`, replacing an earlier fallback
  note and correcting the `SUB/ADD=1` subtract direction from
  `acc - prod` to `prod - acc` (recorded in
  `failure_notes/2026-11-29-am29510-subtract-direction.md`).
- The RND weight (2^15, the LSP MSB) matches AMD `03563B` p. 7-28
  ("adds a bit with a weight of P15 to the multiplier product") and
  scales the verified 12×12 `Am29509` convention (2^11).
- The pre-edge control-sampling semantics (an accumulator operation
  coincident with a control-register load uses the OLD control bits)
  match the `CLKX|CLKY` control register behavior.
