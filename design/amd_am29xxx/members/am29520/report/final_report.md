# Am29520 verification report

## Result

All verification gates pass. The member is complete and awaiting
review.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 scripts/generate_oracle.py --check-table` | PASS — every instruction row of Table 1 (the 4-level push chain, the Am29520-specific B-load and A-load with the first-level-to-second-level move, the I=3 hold), the Table 2 register select, OE gating, and hold across a falling edge match the model |
| Vector generation | `python3 scripts/generate_oracle.py` | 3,037 vectors; every row independently verified against an integer shadow of the register file and mux |
| Lint | `verilator --lint-only -Wall --top-module amd_am29520` | PASS |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — 3,037 clock-state vectors, 4,586 checks, 0 failures |
| Formal bmc | `sby -f formal/amd_am29520.sby bmc` (depth 12, smtbmc z3) | PASS |
| Formal prove | `sby -f formal/amd_am29520.sby prove` (smtbmc z3, k-induction) | PASS |
| Formal cover | `sby -f formal/amd_am29520.sby cover` | PASS — all class reachability cover points hit |
| Synthesis | `sh scripts/run_synth.sh` (yosys `check -assert`) | PASS — 104 cells / 32 flops |

## What is verified

- Every instruction of Table 1: the single 4-level push (A1←D, A2←A1,
  B1←A2, B2←B1) observed at all four mux selects; the B-pipeline load
  (B1←D, B2←B1) and the A-pipeline load (A1←D, A2←A1) with the
  first-level-to-second-level move that distinguishes the Am29520 from
  the Am29521 sibling; the I=3 all-registers hold.
- The Table 2 register select (S1 S0: 00→B2, 01→B1, 10→A2, 11→A1)
  driving the Y port, and the OE (active LOW) three-state gating with
  the register contents unaffected.
- Hold across a falling CLK edge (no commit without a rising edge).
- Formal: the commit contract as a structural shadow (same
  instruction-to-D structure, initial-state alignment assume),
  register equality asserted continuously; the Table 2 mux and OE
  contracts asserted against the register contents; cover reaches
  every instruction class and the mux/OE combos.

## Known limits

- The three-state pad is external to the model (series pad-split
  convention).
- No AC timing; cycle-accurate at CLK (setup 10 ns / hold 3 ns /
  clock-to-out 21 ns recorded but not modeled).
- Power-up state modeled as all-zero (no reset pin; ledger).

## Notes for reviewers

- The instruction semantics come from the Harris HSP9520/9521
  datasheet's Table 1 flow diagrams (the AMD 1986 one-pager carries
  the same logic diagram and prose but no instruction table). The
  Harris part is described by its manufacturer as a pin-for-pin
  compatible replacement for the AM29520/29521, and its Table 1
  agrees with the AMD prose on every documented point.
- The Am29520-vs-29521 difference (move-vs-overwrite on the I=1/I=2
  loads) is exercised by the sibling member's suite with the same
  oracle switched to the '9521 variant.
