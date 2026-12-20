# Am29517 test plan

## Lockstep simulation (primary gate)

Driver walks the generated vector stream (one CLK level per line;
rising edges commit the registers whose active-LOW enables are LOW;
outputs checked post-edge).

Coverage:

1. All four operand-mode combinations with directed operand values
   (±1, the −2^15 × −2^15 overflow case, max-unsigned products).
2. The FA transform in both values (including the (−1)×(−1) footnote)
   and rounding with format-adjust-before-round.
3. Every enable class: both input registers + RND together, each
   input register alone (the other enabled high), ENP alone, all
   enabled high (hold-all), and ENP low with no CLK edge (no commit).
4. FT feedthrough windows and post-FT registered values; the product
   port mux, OEP/OEL three-state enables, and the LSP-through-Y-port
   drive.
5. Random sweep: 4,000 seeded rows over the full pin space (FA=0 rows
   restricted to two's-complement operand modes).

## Formal (SymbiYosys)

- bmc depth 12, prove (k-induction), cover (smtbmc z3): the commit
  contract as a structural shadow — a copy of the DUT flop structure
  clocked by the same CLK/enable logic and capturing independently
  recomputed D expressions — with register equality asserted
  continuously (always-inductive); an initial-state alignment assume
  ties the shadow's power-up to the DUT's; the combinational path and
  port contracts asserted against the recomputed reference; cover
  reaches every operand-mode class, both FA values, rounding,
  feedthrough, and every enable class.

## Lint and synthesis

`verilator --lint-only -Wall`; yosys `check -assert` synthesis with
`-noabc` (abc mapping of the 16×16 array does not converge in
practical time — documented in the script).
