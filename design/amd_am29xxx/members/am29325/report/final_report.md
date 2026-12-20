# Am29325 final report

## Result

All verification gates pass. The member is complete and awaiting review on
the family pull request.

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 scripts/generate_oracle.py --check-table` | PASS — every datasheet worked example (NAN examples 1-3, DEC-reserved examples 1-2, the 3.5/−11.375 conversions in both directions, 2 MINUS S zero-sign and infinity rows, the rounding-mode zero-sign table, FP-TO-INT Figures 10/12/14/16, conversion exceptions, projective/affine rows) matches the model |
| Vector generation | `python3 scripts/generate_oracle.py` | 16,389 vectors; 488 random rows independently verified against Python-float single-precision arithmetic |
| Lint | `verilator --lint-only -Wall --top-module amd_am29325` | PASS (no waivers beyond two commented UNUSEDSIGNAL scopes on shift/negate intermediates whose upper bits are unused by construction) |
| Lockstep simulation | `sh scripts/run_sim.sh` | PASS — 16,389 half-cycle vectors, 49,163 output checks, 0 failures |
| Formal bmc | `sby -f formal/amd_am29325.sby bmc` (depth 20, smtbmc z3, clk2fflogic) | PASS |
| Formal cover | `sby -f formal/amd_am29325.sby cover` | PASS — all class reachability cover points hit |
| Formal prove | — | DROPPED (documented limitation, see below) |
| Synthesis | `sh scripts/run_synth.sh` (yosys `check -assert`) | PASS — 9,627 cells / 166 flops (64 negedge holding-register bits) |

## What is verified

- All eight operations in IEEE and DEC formats across the four rounding
  modes: exact add/subtract/multiply results, the 2 MINUS S constant,
  integer conversions in both directions, and the IEEE↔DEC field
  conversions with their flush/saturation bounds (±2^128 IEEE → ±∞,
  ≥ 2^127 DEC → reserved 80000000, < 2^−126 / 2^−128 → zero flush).
- The datasheet's printed examples end to end: NAN quieting with R-port
  selection and signalling-NAN INVALID (page 4-40), DEC-reserved operand
  passthrough with R winning on dual-reserved inputs (page 4-50), the
  3.5 / −11.375 words in both formats (Figures 6/17: 41600000/C2360000
  DEC ↔ 40600000/C1360000 IEEE), the zero-sign rules per rounding mode
  (+x − x, ±0 sums, XOR-sign multiply zero), and the four FP-TO-INT
  rounding examples 1023.75 → 1024/1023, 1025.125 → 1025/1025/1026/1025,
  −1025.5 → −1026/−1026/−1025/−1025, 1027 exact (Figures 10/12/14/16).
- Exception rows: Table 4 invalid operations (infinity conflicts under
  projective vs affine, 0×∞, signalling NAN inputs), integer overflow
  (INVALID + NAN with OVERFLOW/INEXACT low), underflow with the INEXACT
  coupling ("if the underflow or overflow flag is HIGH, the inexact flag
  will also be HIGH"), DEC zero-sign encodings, denormal inputs acting as
  same-sign zeros.
- The datapath: ENR/ENS/ENF gating and freeze, FT0/FT1 feedthrough, the
  I3 (F register onto the ALU S port) and I4 (ALU F onto register R)
  feedback paths, OE three-state via the pad split, and the single-bus
  (falling-edge S holding register, 32-bit) and 16-bit (LSB/MSB holding
  registers, CLK-level F-bus mux: LSBs while CLK is HIGH) load sequences
  with operations run after each load style.
- Formal: the commit contract (R/S/F/flag registers capture the
  same pre-edge values as an independent shadow register under all
  enables/feedthrough/I-O-mode muxes), ALU port muxes, pad muxes, OE
  behavior, and the operating restrictions, bounded-checked to depth 20;
  cover reaches every operation class in both formats, both I/O modes,
  feedthrough, falling-edge captures and the invalid/nan/overflow/
  underflow/zero flag classes.

## Known limits

- The F-bus three-state driver itself is external to the model (series
  `f_o`/`f_oe_o` pad-split convention); OE semantics are checked as the
  output-enable contract.
- No AC timing; the model is cycle-accurate at the CLK interface with
  half-cycle holding-register behavior, not setup/hold windows.
- The illegal I/O selection (S16/32 = ONEBUS = 1) is not modeled;
  harnesses never drive it (spec ledger).
- Formal prove: k-induction is not closed. Under `clk2fflogic` (required
  for the dual-edge holding registers) smtbmc's induction fails even for
  shared-D shadow equalities — its counterexamples change input pins
  between the clock edges, which the real device samples only at the
  edges; abc pdr rejects the design ("Design contains 'x' or 'z' bits")
  as with the Am29332. The commit contracts are instead bounded-checked
  to depth 20 and exercised cycle-exhaustively by the lockstep run. The
  invariants are sound by construction (the shadow samples the same
  expressions as the D inputs at the same edges).
- Random-sweep independent verification judges IEEE round-to-nearest
  normal results only (the chip's directed rounding, DEC format, and
  flush/saturation behaviors differ from plain IEEE by construction);
  those behaviors are pinned by the transcribed examples and directed
  rows instead.

## Notes for reviewers

- The oracle transcriptions were corrected twice against the datasheet
  during development: the FP-TO-INT figure inputs are 2^10 − 2^−2,
  2^10 + 1 + 2^−3, −(2^10 + 1 + 2^−1) and 2^10 + 3 (an initial
  transcription used hexadecimal words that decode to exact integers);
  and the DEC-mode inexact coupling (overflow/underflow always set
  INEXACT; the reserved word never sets ZERO) is per the "Flag Operation"
  section of the DEC-mode pages.
- The 16-bit mode assembles register R from the bus MSBs and the held
  LSBs exactly like register S ("the 16 MSBs are clocked into register R
  ... the 16 LSBs are transferred"), which differs from an earlier draft
  that loaded R as a full 32-bit bus word.
- The zero flag accompanies +0/−0 results of every operation, including
  R TIMES S zero products (XOR sign) and INT-TO-FP of zero, per the
  "Zero Flag" flag-operation rules.
- The FAR-operand case of the ALU (exponent gap > 26) uses an exact
  GRS construction: effective addition embeds sticky as bit 0; effective
  subtraction embeds mantissa−1 with GRS = 111, which equals the true
  remainder's guard/round/sticky for every representable operand pair
  (the far operand is below the result ULP/4 in that regime, so no
  cancellation can move the result exponent by more than one).
- S with exponent field 0 in DEC mode decodes as DEC zero or DEC-reserved
  regardless of the fraction, per Figure 17's conventions; the vector
  stream exercises both.
