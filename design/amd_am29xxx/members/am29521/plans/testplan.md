# Am29521 test plan

## Lockstep simulation (primary gate)

Driver walks the generated vector stream (one CLK level per line;
rising edges commit per the instruction; outputs checked post-edge).

Coverage:

1. Every instruction row of Table 1 ('9521 column): the 4-level push
   verified at all four mux selects; the B-overwrite (I=1: B1←D with
   B2 holding) and A-overwrite (I=2: A1←D with A2 holding) — the
   overwrite-vs-move distinction from the Am29520 sibling; the I=3
   hold.
2. The Table 2 register select: all four mux codes after a known stack
   state.
3. OE gating: disabled (Z) and enabled windows, with the register
   contents unaffected.
4. Hold across a falling CLK edge (no commit without a rising edge).
5. A 4-level push sequence (four pushes) observed at all four mux
   selects.
6. Random sweep: 3,000 seeded rows over the full pin space.

## Formal (SymbiYosys)

- bmc depth 12, prove (k-induction), cover (smtbmc z3): the commit
  contract as a structural shadow (same instruction-to-D structure
  with the VARIANT_9521 overwrite behavior, initial-state alignment
  assume), register equality asserted continuously; the Table 2 mux
  and OE contracts asserted against the register contents; cover
  reaches every instruction class, the overwrite distinction, and the
  mux/OE combos.

## Lint and synthesis

`verilator --lint-only -Wall`; yosys `check -assert` synthesis.
