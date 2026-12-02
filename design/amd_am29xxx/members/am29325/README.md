# Am29325 32-bit floating-point processor

AMD's Am29325 (1985 advanced information in the *Am29300 Family Handbook*;
full datasheet in the 1988 *Am29C300/29300 Data Book*, pages 4-24..4-56) is
the floating-point companion of the Am29332: a 32-bit ECL floating-point
processor for bit-slice systems. Two registered input buses (R, S) and one
registered output bus (F) carry IEEE single-precision operands; an internal
ALU performs the eight operations R PLUS S, R MINUS S, R TIMES S, 2 MINUS S,
INT-TO-FP, FP-TO-INT, IEEE-TO-DEC and DEC-TO-IEEE under the four IEEE
rounding modes, with six status flags (INVALID, INEXACT, NAN, OVERFLOW,
UNDERFLOW, ZERO) registered alongside F. DEC (VAX F_floating) format is
supported on the same buses — the IEEE/DEC pin selects the arithmetic
format, and the conversion operations cross formats regardless of the pin.
Three I/O datapath modes (32-bit two-bus, 32-bit single-bus with a
falling-edge S holding register, and 16-bit with LSB/MSB holding registers
and a CLK-level-multiplexed F bus) interface 16- and 32-bit host systems.
The part has no reset pin; power-up state is modeled as all-zero (spec
ledger). The Am29C325 CMOS derivative shares this contract.

## Implementation

`src/amd_am29325.sv` models the full datapath: both-format decode (IEEE
bias 127 with denormals-as-zero flush; DEC bias 128 with .1f mantissa and
the e=0 reserved/zero cases), the eight operations with exact-magnitude
arithmetic (operand alignment by exponent difference, 50-bit exact sums and
48-bit products, a far-operand guard/round/sticky construction for the
exponent-gap cases), the shared rounder/packer (IEEE ties-to-even, DEC
ties-to-larger-magnitude, sign-aware directed rounding, IEEE >= 2^128
saturation to ±∞, DEC >= 2^127 saturation to reserved 80000000, flush to
signed/positive zero below 2^−126 / 2^−128), the Table 4 invalid-operation
and infinity rules (projective vs affine), input-NAN quieting (R port
wins), DEC-reserved passthrough, the integer conversion bounds, and the
R/S/F register file with ENR/ENS/ENF enables, FT0/FT1 feedthrough, I3/I4
port multiplexers and the three I/O modes. The F bus is exposed as the
`f_o`/`f_oe_o` pad split; flags on `flag_o`.

## Verification

- `scripts/generate_oracle.py` is the external functional oracle. Its
  `--check-table` guard asserts the datasheet's printed worked examples —
  NAN examples 1-3 (page 4-40 quieting and R-port selection), DEC-reserved
  examples 1-2 (page 4-50), the 3.5 / −11.375 format examples in both
  directions (Figures 6/17), the 2 MINUS S zero-sign rule and its infinity
  rows, the zero-sign rules of the rounding-mode table, and the FP-TO-INT
  rounding examples of Figures 10/12/14/16 (2^10 − 2^−2, 2^10 + 1 + 2^−3,
  −(2^10 + 1 + 2^−1), 2^10 + 3 across all four modes) — against the model.
  The random sweep rows in IEEE round-to-nearest mode are additionally
  checked against independent Python-float single-precision arithmetic
  (488 verified vectors), never against the model itself.
- Lockstep simulation drives 16,389 half-cycle vectors (49,163 output
  checks, 0 failures): every operation in both formats and all four
  rounding modes, all worked examples, directed exceptions (invalid rows,
  0×∞, integer overflow, underflow/overflow boundaries in both formats),
  zero-sign cases per rounding mode, register-enable freeze and feedback
  (I3/I4), FT0/FT1 feedthrough windows, OE three-state, single-bus and
  16-bit load sequences, and 4,000 seeded random operand rows with
  fillers that keep the clock strictly alternating for the RTL driver.
- SymbiYosys: bmc depth 20 (smtbmc z3, clk2fflogic for the dual-edge
  holding registers) PASS; cover PASS (every operation class in both
  formats, both non-32-bit I/O modes, feedthrough, enables, and the
  invalid/nan/overflow/underflow/zero flag classes all reached). The
  k-induction prove task was dropped: under clk2fflogic the smtbmc
  induction could not close even shared-D shadow equalities (the solver's
  counterexamples rely on input changes between the clock edges), and abc
  pdr rejects the design's port structure — the limitation is recorded in
  `plans/testplan.md` and `report/final_report.md`.
- Yosys synthesis `check -assert` PASS (~9.6k cells, 166 flops including
  the 64 negedge-clocked holding-register bits).

See `spec/spec.md` for the full contract and assumption ledger, and
`report/final_report.md` for the run log.
