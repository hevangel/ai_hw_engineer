# Am29509 verification report

## Result

All verification gates pass. The member is complete and awaiting
review.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 scripts/generate_oracle.py --check-table` | PASS — all operand modes (TC and unsigned, ±1, the −2^11 × −2^11 case, max-unsigned), the 27-bit extension, RND with the 2^11 carry, all four accumulator functions (LOAD/ADD/SUBTRACT/PRELOAD), the Table 1 preload gating, and the CLKX\|CLKY OR-gate control-register subtlety match the model |
| Vector generation | `python3 scripts/generate_oracle.py` | 4,132 vectors; every row independently verified against exact Python integer arithmetic (pre-edge and post-edge views) |
| Lint | `verilator --lint-only -Wall --top-module amd_am29509` | PASS |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — 4,132 clock-state vectors, 15,796 checks, 0 failures |
| Formal bmc | `sby -f formal/amd_am29509.sby bmc` (depth 12, smtbmc z3, clk2fflogic) | PASS |
| Formal prove | `sby -f formal/amd_am29509.sby prove` (smtbmc z3, k-induction) | PASS |
| Formal cover | `sby -f formal/amd_am29509.sby cover` | PASS — all class reachability cover points hit |
| Synthesis | `sh scripts/run_synth.sh` (yosys `check -assert`, `-noabc`) | PASS — 2,077 cells / 28 flops (63 + 12 + 12 + 12 + 3 + 2 = the X/Y/control/accumulator registers) |

## What is verified

- The exact 24-bit product for both operand modes (TC × TC and
  unsigned × unsigned) with the registered TC control, and the 27-bit
  zero-fill (TC=0) / sign-extension (TC=1) path.
- Rounding: the registered RND adds a 2^11-weight bit to the extended
  product (the LSP MSB), rounding the MSP toward the full product.
- The accumulator functions per Table 2: LOAD (PREL=0, ACC=0), ADD
  (PREL=0, ACC=1, SUB/ADD=0), SUBTRACT (PREL=0, ACC=1, SUB/ADD=1),
  and PRELOAD (PREL=1) — committed at the rising CLKp edge, with the
  accumulator sampling the PRE-EDGE control bits (a same-edge
  control-register commit does not affect the accumulator operation).
- The preload path: per-section capture gated by the respective
  LEx/OEx pin HIGH during PREL (Table 1's PL rows).
- The control register's CLKX\|CLKY OR-gate capture (including the
  negative case: a CLKY rise while CLKX is held HIGH captures
  nothing).
- Ports: the dual-function LEx/OEx pins (active-LOW output enables
  when PREL=0, active-HIGH preload enables when PREL=1, Table 1's
  Q/Z/PL rows) on all three sections.
- Formal: the commit contract as a structural shadow (same
  clock/enable-to-D structure, initial-state alignment assume,
  independently recomputed D expressions), register equality asserted
  continuously; the accumulator arithmetic contract asserted against
  the recomputed reference; cover reaches both operand modes,
  rounding, every accumulator function, preload, and the enable
  combos.

## Known limits

- The three-state pads are external to the model (series pad-split
  convention); the P-port bidirectional behavior is modeled through
  the pad inputs and the OE outputs.
- No AC timing; cycle-accurate at the three clock interfaces.
- Power-up state modeled as all-zero (no reset pin; ledger).
- Synthesis uses `-noabc` (abc mapping of the multiplier array does
  not converge in practical time); the gate is the structural
  `check -assert` on generic cells.
- The P-port input values seen by the preload capture are the
  vector's pad fields; vectors that drive the ports in normal-output
  mode set the pad fields to the expected driven value (wired-back
  convention, ledger).

## Notes for reviewers

- The lockstep run caught the model's accumulator-sampling bug: the
  first model draft read the control register AFTER committing the
  same-edge control update, so an accumulator operation coincident
  with a control-register load used the NEW control bits — the
  hardware samples all pre-edge values simultaneously. The register-
  trace diff against the RTL located it (the RTL was right).
- The formal reference needed the same isolated-wire multiply pattern
  as the Am29516 (the mixed signed/unsigned ternary corrupts the
  signed context in yosys elaboration), plus a slice-width fix
  (ref_prod24 was truncated to 12 bits in the first draft).
- The CMOS datasheet (Am29C509, 04986E) is the functional contract of
  record for the bipolar Am29509; the 1986 handbook chapter agrees on
  the architecture.
