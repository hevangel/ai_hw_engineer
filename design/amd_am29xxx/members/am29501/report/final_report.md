# Am29501(A) final report

## Result

All verification gates pass. The member is complete and awaiting review.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 scripts/generate_oracle.py --check-table` | PASS — every Control Input Function Table encoding (Tables 1-11, all 24 port-output and 24 register-source rows, all 16 ALU instructions) plus the functional flows (six-register ring circulation, DIO/MIO/MI steering, sign-extend operand, carry-mode boundaries, true-borrow subtraction) match the model |
| Vector generation | `python3 scripts/generate_oracle.py` | 3,068 vectors from 1,534 rows; every row independently verified against integer arithmetic (pre-edge and post-edge views) |
| Lint | `verilator --lint-only -Wall --top-module amd_am29501a` | PASS (two commented UNUSEDSIGNAL scopes on adder intermediates whose low bits are not read) |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — 3,068 half-cycle vectors, 27,730 output checks, 0 failures |
| Formal bmc | `sby -f formal/amd_am29501a.sby bmc` (depth 12, smtbmc z3) | PASS |
| Formal prove | `sby -f formal/amd_am29501a.sby prove` (smtbmc z3, k-induction) | PASS — temporal induction successful |
| Formal cover | `sby -f formal/amd_am29501a.sby cover` | PASS — all class reachability cover points hit |
| Synthesis | `sh scripts/run_synth.sh` (yosys `check -assert`) | PASS — 957 cells / 48 flops (6 × 8 register bits; the die is documented at 850 gates) |
| `scripts/run_all.sh` | all gates in one run | PASS |

## What is verified

- All 29 instruction bits as direct decodes: DIO output select (A2/A3/
  B2/B3 + I0 disable), MIO output select (six registers + ALU + DI
  passthrough + I1 disable), each register's four source codes
  (MSP/LSP port inputs, ALU, preceding register, hold), ALU R and S
  operand selection (six registers, sign-extend input bussed to all
  bits, arithmetic zero, MSP/LSP port inputs).
- All 16 ALU instructions: the four arithmetic operations through one
  effective adder (R + S + CIN; the true-borrow subtractions R − S −
  CIN and −R + S − CIN realized as R + ~S + ~CIN and S + ~R + ~CIN)
  under the three arithmetic carry modes (normal with internal carry
  and P/G, inhibit with COUT=L/P=H/G=H, force with COUT=H/G=L), and
  the four logic operations (XOR/AND/NOT-R/OR) with inactive carries.
- Status pins: COUT per the carry-mode table, OVR as the XOR of the
  carries into and out of the ALU MSB, the active-LOW P/G lookahead
  pair, SE_OUT = S-operand MSB, ZERO on an all-LOW ALU result.
- The register pipeline: simultaneous independent commits (including
  register-from-register moves and the six-register ring), all mux
  sources sampled from pre-edge state, the DIO→A1→…→MIO→A2→ALU
  steering flows, and the post-edge combinational pin view.
- Formal: the commit contract for all six registers ($past-sampled
  pre-edge mux expressions — proven by k-induction, depth 12), the
  port-output mux and enable contracts, the operand-mux identities,
  the carry-mode overrides, OVR/Y packing, and the ZERO/SE_OUT pin
  definitions; cover reaches every op/mode class, both disables, the
  operand specials, and the register-source classes.

## Known limits

- The three-state DIO/MIO pads and the open-collector ZERO pad are
  external to the model (series `*_o`/`*_oe_o` pad-split convention).
- No AC timing; the datasheet's setup/hold/clock-to-out numbers are
  recorded in the transcription but not modeled.
- Power-up state modeled as all-zero (no reset pin; spec ledger).
- The P/G pin values in normal/force mode are the classic Am2902-style
  pair computed on the effective adder operands (spec ledger — the
  datasheet defines the pins only as "outputs of the internal ALU"
  with the mode-table overrides).
- The DIP pinout transcription of the doubled DIO pin pairs is
  flagged in the sources; packaging only, the logical model is
  pin-order independent.

## Notes for reviewers

- The page-7 functional prose swaps the R and S operand descriptions
  relative to Tables 10/11; the tables (which match the block
  diagram's S SOURCE MUX MSP/LSP inputs and the R-side sign-extend/
  zero specials) are implemented — spec ledger note.
- The lockstep run caught a real RTL bug the check-table could not:
  the logic-operation case items were shifted one position (XOR/AND/
  NOT/OR decoded as AND/NOT/OR/XOR); directed rows covered all 16
  instructions with register reads but the divergence only became
  visible through random rows whose operands exposed the register
  contents. The register-trace diff (work/tools/dbg29501_*) located
  it at the first diverging commit.
- The verification vectors exercise the post-edge pin view (what the
  driver checks after each edge) and the model additionally checks
  the pre-edge view (what the registers capture) independently in the
  generator, so both the commit semantics and the pin timing contract
  are pinned.
- One model covers the Am29501 (issue #182) and the Am29501A (issue
  #231): the only documented difference is speed/plug-in
  compatibility (1986 handbook p. 129); the May 1987 A datasheet is
  the contract of record.
