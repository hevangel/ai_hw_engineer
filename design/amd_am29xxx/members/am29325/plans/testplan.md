# Am29325 test plan

## Lockstep simulation (primary gate)

Driver walks the generated vector stream (half-cycle rows: each row
carries a CLK level; state updates happen at both edges per the mode).

Coverage:

1. All eight operations in IEEE and DEC modes at all four rounding modes
   with directed operands: exact results, round-up/down/tie cases,
   overflows (±2^128 boundaries IEEE, ±2^127 DEC), underflows
   (2^−126 / 2^−128 boundaries), zero-sign rules per rounding mode.
2. The manual's worked examples: NAN examples 1-3 (quieting, R-port
   selection, signalling detection), DEC-reserved examples 1-2,
   DEC↔IEEE conversions of the format examples (3.5, −11.375), the
   2 MINUS S zero-sign rule (S = 2), FP-TO-INT rounding examples from
   Figures 10/12/14/16 (1023.75, 1025.125, −1025.5, 1027 across all four
   modes).
3. Exceptions: invalid table rows (projective infinity conflicts, 0×∞,
   signalling NAN inputs, FP-TO-INT overflow/NAN), integer overflow
   (overflow/inexact stay low), denormal inputs flushed to zero, DEC
   reserved-operand passthrough (single and dual).
4. Datapath: R/S/F register enables, FT0/FT1 feedthrough (including the
   I3 = 1 feedback path F→ALU-S and I4 = 1 feedback F→R), OE three-state
   (pad-split f_o/f_oe_o), flag register timing under FT1.
5. I/O modes: single-bus sequence (S through the falling-edge holding
   register), 16-bit mode sequences (LSB/MSB split loads, F-bus LSB/MSB
   muxing by CLK level), with operations run after each load style.
6. Random sweeps: random operands per operation/format/rounding with
   independent arithmetic verification, random register enables and
   feedthrough, HOLD-freeze patterns.

## Formal (SymbiYosys)

- bmc depth 20 (smtbmc z3; `clk2fflogic` for the dual-edge holding
  registers): the commit contract via shadow registers that sample the
  same pre-edge values as the D-input muxes (R/S/F/flags), the ALU port
  mux contracts, the pad split and OE/FT1/16-bit F-bus output muxes, and
  the datasheet operating restrictions (I3 low under FT1, I4 low under
  FT0, no S16/32+ONEBUS).
- cover: each operation class in both formats, each I/O mode, feedthrough
  paths, falling-edge capture windows, exception flag combinations.
- Pad-level tri-state logic is verified in simulation (documented scope).
- Known limitation: the k-induction prove task was dropped. Under
  `clk2fflogic` smtbmc's induction could not close even shared-D shadow
  equalities (its counterexamples change input pins between the clock
  edges), and abc pdr rejects the design's port structure ("Design
  contains 'x' or 'z' bits") as with the Am29332. The commit contracts
  are bounded-checked by bmc to depth 20 and exercised exhaustively by
  the lockstep run.

## Lint and synthesis

`verilator --lint-only -Wall`; yosys `check -assert` synthesis.
