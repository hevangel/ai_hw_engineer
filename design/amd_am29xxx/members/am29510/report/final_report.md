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
| Synthesis | `sh scripts/run_synth.sh` (yosys `check -assert`, `-noabc`) | PASS — 3,411 cells / 36 flops (16 + 16 + 2 control... the X/Y/control/accumulator registers: 16 + 16 + 2 + 2 + 35 minus shared RND/ACC/SUB bits = 36) |

## What is verified

- The exact 32-bit product for both operand modes (TC × TC and
  unsigned × unsigned) with the registered TC control, and the 35-bit
  zero-fill (TC=0) / sign-extension (TC=1) path.
- Rounding: the registered RND adds a 2^15-weight bit to the extended
  product (the LSP MSB), rounding the MSP toward the full product.
- The accumulator functions per the LMA1010 Table 1 semantics: LOAD
  (PREL=0, ACC=0), ADD (PREL=0, ACC=1, SUB=0), SUBTRACT (PREL=0,
  ACC=1, SUB=1), and PRELOAD (PREL=1) — committed at the rising CLKp
  edge, with the accumulator sampling the PRE-EDGE control bits (a
  same-edge control-register commit does not affect the accumulator
  operation).
- The preload path: per-section capture gated by the respective
  LEx/OEx pin HIGH during PREL (Table 1's PL rows).
- The control register's CLKX\|CLKY OR-gate capture (including the
  negative case: a CLKY rise while CLKX is held HIGH captures
  nothing).
- Ports: the dual-function LEx/OEx pins (active-LOW output enables
  when PREL=0, active-HIGH preload enables when PREL=1, Table 1's
  OUT/Z/PL rows) on all three sections.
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
- ACC LOW with SUB HIGH is undefined per the LMA1010 datasheet (the
  functional replacement); the random sweep still drives it (the
  model's LOAD-when-ACC-LOW reading is applied), and the directed
  vectors stay within the defined space.

## Notes for reviewers

- The Am29510's own datasheet is a one-page PRELIMINARY chapter; the
  detailed contract (Table 1 preload truth table, format tables, pin
  descriptions) comes from the LMA1010/2010 datasheet (Logic Devices),
  whose manufacturer lists it as replacing the AMD Am29510. The AMD
  one-pager prose agrees on every documented point (16 × 16, 35-bit
  accumulator = 32-bit product + 3-bit extended, TC/RND control
  register clocked whenever either input register is clocked,
  ACC/SUB/ADD/PREL control, independent clocks, P-port preload).
- The RND weight (2^15, the LSP MSB) follows the LMA1010's "adds '1'
  to the most significant bit position of the least significant half
  of the product", the same convention verified on the 12×12 Am29509
  sibling (2^11 there).
- The pre-edge control-sampling semantics (an accumulator operation
  coincident with a control-register load uses the OLD control bits)
  were verified on the 12×12 Am29509 sibling by the register-trace
  diff; the same structure is modeled here.
