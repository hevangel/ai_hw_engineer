# Am29517 verification report

## Result

All verification gates pass. The member is complete and awaiting
review.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 scripts/generate_oracle.py --check-table` | PASS — all four operand-mode combinations, the FA transform with the (−1)×(−1) footnote, rounding, port mux/enables, and every enable class (both inputs, each input alone, ENP alone, hold-all, ENP-without-edge) match the model |
| Vector generation | `python3 scripts/generate_oracle.py` | 4,111 vectors; every row independently verified against exact Python integer arithmetic |
| Lint | `verilator --lint-only -Wall --top-module amd_am29517` | PASS |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — 4,111 clock-state vectors, 12,286 checks, 0 failures |
| Formal bmc | `sby -f formal/amd_am29517.sby bmc` (depth 12, smtbmc z3) | PASS |
| Formal prove | `sby -f formal/amd_am29517.sby prove` (smtbmc z3, k-induction) | PASS |
| Formal cover | `sby -f formal/amd_am29517.sby cover` | PASS — all class reachability cover points hit |
| Synthesis | `sh scripts/run_synth.sh` (yosys `check -assert`, `-noabc`) | PASS — 4,597 cells (documented die: ~7,300 gates) |

## What is verified

- The exact 32-bit product for all four operand-mode combinations
  with the registered XM/YM mode controls (datapath identical to the
  Am29516 sibling; the independent verification lives in the lockstep
  oracle's exact integer arithmetic).
- The FA format adjust in both values (including the (−1)×(−1)
  overflow footnote) and rounding with format-adjust-before-round.
- The Am29517-specific register structure: a single CLK with
  active-LOW ENX (X data + X_M + RND), ENY (Y data + Y_M + RND), and
  ENP (the entire product) register enables — every enable class
  committed and held as specified, with RND capturing whenever either
  input enable is LOW at the edge.
- FT feedthrough windows; the MSPSEL multiplexer, OEP/OEL three-state
  enables, and the LSP routed to the Y port.
- Formal: the commit contract as a structural shadow (same
  clock/enable-to-D structure, initial-state alignment assume,
  independently recomputed D expressions), register equality asserted
  continuously; the combinational path and port contracts asserted
  against the recomputed reference; cover reaches every operand-mode
  class, both FA values, rounding, feedthrough, and every enable
  class.

## Known limits

- The three-state pads are external to the model (series pad-split
  convention).
- No AC timing; cycle-accurate at the CLK interface (EN setup 15 ns /
  hold 0 ns recorded but not modeled).
- Power-up state modeled as all-zero (no reset pin; ledger).
- Synthesis uses `-noabc` (abc mapping of the multiplier array does
  not converge in practical time); the gate is the structural
  `check -assert` on generic cells.
- The Y register samples the Y-pin input regardless of OEL; the
  vectors model the wired-back LSP case by driving the expected value
  on the pad (ledger).

## Notes for reviewers

- The formal commit contract needed two tooling-specific fixes that
  are recorded here for future members: (1) the reference multiply is
  written with isolated per-mode wires — a ternary mixing signed and
  unsigned multiply branches corrupts the signed context in yosys
  elaboration; (2) the structural shadow's power-up is tied to the
  DUT's with an initial assume, since smtbmc explores an arbitrary
  initial register state (the contract is that equal starting states
  stay equal, which pins the commit logic).
- The CMOS datasheet (Am29C516A/29C517A, 09130B) is the functional
  contract of record for the bipolar Am29517; the single-clock
  architecture with ENX/ENY/ENP is the variant this member models.
