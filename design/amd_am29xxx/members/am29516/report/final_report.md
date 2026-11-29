# Am29516 verification report

## Result

All verification gates pass. The member is complete and awaiting
review.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 scripts/generate_oracle.py --check-table` | PASS — all four operand-mode combinations (including the −2^15 × −2^15 case and max-unsigned products), the FA transform with the (−1)×(−1) footnote, rounding with format-adjust-before-round (including the LSP-MSB carry into the MSP), port mux/enables, register commit rules, and the RND OR-gate subtlety match the model |
| Vector generation | `python3 scripts/generate_oracle.py` | 4,085 vectors; every row independently verified against exact Python integer arithmetic in the pre-edge and post-edge views |
| Lint | `verilator --lint-only -Wall --top-module amd_am29516` | PASS |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — 4,085 clock-state vectors, 12,104 checks, 0 failures |
| Formal bmc | `sby -f formal/amd_am29516.sby bmc` (depth 12, smtbmc z3, clk2fflogic) | PASS |
| Formal prove | `sby -f formal/amd_am29516.sby prove` (smtbmc z3, k-induction) | PASS |
| Formal cover | `sby -f formal/amd_am29516.sby cover` | PASS — all class reachability cover points hit |
| Synthesis | `sh scripts/run_synth.sh` (yosys `check -assert`, `-noabc`) | PASS — 4,595 cells / 67 flops (documented die: ~7,300 gates) |

## What is verified

- The exact 32-bit product for all four operand-mode combinations
  (two's complement × two's complement, unsigned × unsigned, and both
  mixed → two's complement), with the registered XM/YM mode controls.
- The FA format adjust: full 32-bit product (HIGH) and the
  left-shifted 31-bit form (LOW) with the product sign replicated in
  the LSP MSB — including the (−1)×(−1) overflow reading as −1.0.
- Rounding: the registered RND adds 0x8000 to the adjusted product
  word ("format adjust takes place on a product before it is
  rounded"), with the carry rounding the MSP.
- Register commit rules: independent CLKX/CLKY/CLKM/CLK L edges, the
  RND control register's CLKX|CLKY OR-gate capture (including the
  negative case), FT feedthrough windows, and the post-FT registered
  values.
- Ports: the MSPSEL multiplexer (LOW = MSP, MPY16HJ-compatible), OEP
  and OEL three-state enables, and the LSP routed to the Y port.
- Formal: the commit contract as a structural shadow (same
  clock-to-D structure, independently recomputed D expressions),
  register equality asserted continuously; the combinational
  path and port contracts asserted against the recomputed reference;
  cover reaches every operand-mode class, both FA values, rounding,
  feedthrough, and the port combos.

## Known limits

- The three-state pads are external to the model (series pad-split
  convention).
- No AC timing; the datasheet's setup/hold/propagation numbers are
  recorded but not modeled.
- Power-up state modeled as all-zero (no reset pin; ledger).
- Synthesis uses `-noabc` (abc mapping of the multiplier array does
  not converge in practical time); the gate is the structural
  `check -assert` on generic cells.
- The Y register samples the Y-pin input regardless of OEL; the
  vectors model the wired-back LSP case by driving the expected value
  on the pad (ledger).

## Notes for reviewers

- The RND control register is clocked by the OR gate of CLKX and CLKY
  (block diagram): a CLKY rise while CLKX is held HIGH produces no
  OR-gate edge and no RND capture. The lockstep run caught the first
  RTL/model divergence here (an OR-gated flop vs a per-clock capture
  in the first model draft); the check-table pins the negative case
  explicitly.
- The formal reference multiply is written with isolated per-mode
  wires: a ternary mixing signed and unsigned multiply branches
  corrupts the signed context in yosys elaboration (the DUT uses
  if/else statements). The fault appeared as high-16-bit differences
  between the DUT and reference products in the first formal run.
- The CMOS datasheet (Am29C516A/29C517A, 09130B) is the functional
  contract of record for the bipolar Am29516; the 1986 handbook
  chapter agrees on the architecture. The single-clock Am29517 is the
  sibling member with its own verification suite.
