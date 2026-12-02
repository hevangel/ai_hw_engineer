# Am29501 / Am29501A multi-port pipelined processor

AMD's Am29501A (Issue Date May 1987, publication 03564 Rev B; announced as
ADVANCED INFORMATION in the 1986 *Am29500 Family Handbook* as the "speed
improved version of the Am29501", which it is plug-in compatible with) is
the pipelined register-ALU of the Am29500 array-processing family. An
8-bit Byte-Slice(TM) building block: a six-register (A1-A3, B1-B3) pipeline
register file whose four-input muxes can hold, load from the ALU, load
from the I/O ports, or pass to the "preceding" register (forming a
pipelined ring when all six are so programmed); an 8-bit ALU with full
internal carry lookahead offering four arithmetic operations (R+S+CIN,
R−S−CIN with a true-borrow carry convention, R+CIN, −R+S−CIN) under
normal/inhibit/force carry modes and four logic operations
(XOR/AND/NOT/OR); three byte-wide I/O ports (DIO and MIO bidirectional,
MI input) that let operands reach an auxiliary multiplier from any point
in the pipeline; and status pins COUT/OVR/P/G/SE_OUT/ZERO for multi-
precision expansion. The part is controlled by 29 direct microcode bits
(I0-I28) with no instruction encoding — every bit drives a multiplexer
or the ALU directly, so all operation combinations are legal every cycle.
The 1986 handbook's Chapter 4 array-processor design uses four Am29501s
as REAL LSB/MSB and IMAG LSB/MSB slices cascaded through CIN/PG. The
part has no reset pin; power-up state is modeled as all-zero (spec
ledger). One model covers both issue #182's Am29501 and issue #231's
Am29501A — the only documented difference is speed.

## Implementation

`src/amd_am29501a.sv` models the full datapath: the three port-output
muxes with the DIO/MIO pad split (`*_o`/`*_oe_o`; the pad inputs stay
readable as DI/LSP regardless of the enable), the six register-source
muxes with simultaneous pre-edge sampling, the ALU operand muxes
(six registers, sign-extend input, arithmetic zero, MSP/LSP), the
effective-adder ALU (one adder realizes all four arithmetic operations,
with the true-borrow subtractions as complemented-operand adds), the
four carry modes with their COUT/P/G overrides, OVR from the MSB carry
pair, and the SE_OUT/ZERO pins.

## Verification

- `scripts/generate_oracle.py` is the external functional oracle. Its
  `--check-table` guard asserts the datasheet's printed contract — every
  Control Input Function Table encoding (Tables 1-11) and the functional-
  description flows (the six-register ring, DIO→A1/B1→MIO→A2/B2→ALU
  steering, the sign-extend operand path, carry-mode boundaries, true-
  borrow subtraction) — against the model. The random sweep is checked
  against independent integer arithmetic (mod-256 two's-complement with
  byte-lookahead P/G and MSB-carry-pair OVR), never against the model.
- Lockstep simulation drives 3,068 half-cycle vectors (27,730 output
  checks, 0 failures): all table encodings, directed flows, and seeded
  random control words, with the pin view checked after every edge.
- SymbiYosys: bmc depth 12 (smtbmc z3) PASS; prove (k-induction) PASS —
  the commit contract of all six registers is expressed with $past-
  sampled pre-edge mux expressions; cover PASS (every op/mode class,
  both port disables, operand specials, register-source classes).
- Yosys synthesis `check -assert` PASS (957 cells, 48 flops — the
  documented die is 850 gates).

See `spec/spec.md` for the full contract and assumption ledger, and
`report/final_report.md` for the run log.
