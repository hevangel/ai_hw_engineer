# Am29521 verification report

## Result

All verification gates pass. The member is complete and awaiting
review.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 scripts/generate_oracle.py --variant-9521 --check-table` | PASS — every instruction row of Table 1 ('9521 column): the 4-level push, the B-overwrite (I=1: B1←D with B2 holding), the A-overwrite (I=2: A1←D with A2 holding), the I=3 hold; the Table 2 register select; OE gating; hold across a falling edge |
| Vector generation | `python3 scripts/generate_oracle.py --variant-9521` | 3,037 vectors; every row independently verified against an integer shadow of the register file and mux |
| Lint | `verilator --lint-only -Wall --top-module amd_am29521` | PASS |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — 3,037 clock-state vectors, 4,586 checks, 0 failures |
| Formal bmc | `sby -f formal/amd_am29521.sby bmc` (depth 12, smtbmc z3) | PASS |
| Formal prove | `sby -f formal/amd_am29521.sby prove` (smtbmc z3, k-induction) | PASS |
| Formal cover | `sby -f formal/amd_am29521.sby cover` | PASS — all class reachability cover points hit |
| Synthesis | `sh scripts/run_synth.sh` (yosys `check -assert`) | PASS — 104 cells / 32 flops |

## What is verified

- The Am29521-specific instruction semantics: the first-level loads
  OVERWRITE (B1←D with B2 holding on I=1; A1←D with A2 holding on
  I=2) — the divergence from the Am29520 sibling's move behavior, per
  Table 1's '9521 column.
- The single 4-level push (I=0: A1←D, A2←A1, B1←A2, B2←B1), observed
  at all four mux selects, identical to the '9520.
- The I=3 all-registers hold, including across a falling CLK edge.
- The Table 2 register select driving the Y port, and the OE
  (active LOW) three-state gating with the register contents
  unaffected.
- Formal: the commit contract as a structural shadow (same
  instruction-to-D structure with the VARIANT_9521 overwrite
  behavior, initial-state alignment assume), register equality
  asserted continuously; the Table 2 mux and OE contracts asserted
  against the register contents; cover reaches every instruction
  class, the overwrite distinction (A1 ≠ B1 at a B-load edge), and
  the mux/OE combos.

## Known limits

- The three-state pad is external to the model (series pad-split
  convention).
- No AC timing; cycle-accurate at CLK (setup 10 ns / hold 3 ns /
  clock-to-out 21 ns recorded but not modeled).
- Power-up state modeled as all-zero (no reset pin; ledger).

## Notes for reviewers

- The datapath contract and its evidence are shared with the Am29520
  sibling; the two members differ only in the I=1/I=2 first-level
  load semantics (overwrite vs move), which is parameterized in the
  RTL and exercised separately by each member's suite.
- The instruction semantics come from the Harris HSP9520/9521
  datasheet's Table 1 flow diagrams; the AMD 1986 one-pager prose
  agrees on the overwrite behavior and the I=3 NO-OP.
