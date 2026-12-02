# Am29520 test plan

## Lockstep simulation (primary gate)

Driver walks the generated vector stream (one CLK level per line;
rising edges commit per the instruction; outputs checked post-edge).

Coverage:

1. Every instruction row of Table 1: the 4-level push (I=0) with the
   full A1←D, A2←A1, B1←A2, B2←B1 chain verified at the mux; the
   Am29520-specific B-load (I=1) and A-load (I=2) with the
   first-level-to-second-level move; the I=3 hold.
2. The Table 2 register select: all four mux codes observed after a
   known stack state.
3. OE gating: disabled (Z) and enabled windows, with the register
   contents unaffected.
4. Hold across a falling CLK edge (no commit without a rising edge).
5. A 4-level push sequence (four pushes) observed at all four mux
   selects.
6. Random sweep: 3,000 seeded rows over the full pin space.

## Formal (SymbiYosys)

- bmc depth 12, prove (k-induction), cover (smtbmc z3): the commit
  contract as a structural shadow (same instruction-to-D structure,
  initial-state alignment assume), register equality asserted
  continuously; the Table 2 mux and OE contracts asserted against the
  register contents; cover reaches every instruction class, the
  overwrite-vs-move distinction, and the mux/OE combos.

## Lint and synthesis

`verilator --lint-only -Wall`; yosys `check -assert` synthesis.
