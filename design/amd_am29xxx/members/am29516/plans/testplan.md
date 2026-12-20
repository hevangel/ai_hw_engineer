# Am29516 test plan

## Lockstep simulation (primary gate)

Driver walks the generated vector stream (one clock-state tuple per
line; every rising clock edge commits; outputs checked post-edge).

Coverage:

1. All four operand-mode combinations (TC×TC, unsigned×unsigned, and
   both mixed) with directed operand values including ±1, the
   −2^15 × −2^15 overflow case, and max-unsigned products.
2. The FA transform in both values, with the (−1)×(−1) footnote case
   (FA=0 reads the overflow product as −1.0) and the FA=0 small-
   product doubling; rounding with format-adjust-before-round,
   including the carry out of the LSP MSB into the MSP.
3. Register commit rules: independent CLKX/CLKY/CLKM/CLK L edges,
   holds (clock held high), the RND control register's CLKX|CLKY
   OR-gate capture (including the negative case: CLKY rising while
   CLKX is held HIGH captures no RND).
4. FT feedthrough windows and post-FT registered values; the product
   port mux (MSPSEL both values), OEP/OEL three-state enables, and
   the LSP-through-Y-port drive.
5. Random sweep: 4,000 seeded rows over the full pin space (FA=0 rows
   restricted to two's-complement operand modes per the datasheet's
   unsigned-restriction note).

## Formal (SymbiYosys)

- bmc depth 12, prove (k-induction), cover (smtbmc z3; `clk2fflogic`
  for the derived CLKX|CLKY control-register clock): the commit
  contract as a structural shadow — a copy of the DUT flop structure
  driven by the same clocks and independently recomputed D
  expressions — with register equality asserted continuously
  (always-inductive); the combinational multiply/FA/round path and
  the port mux/enable contracts asserted against the recomputed
  reference; cover reaches every operand-mode class, both FA values,
  rounding, feedthrough, and the port combos.
- The multiplier arithmetic's independent verification is the
  lockstep oracle (exact Python integer arithmetic); the formal
  reference recomputes the same arithmetic as an elaboration
  cross-check (documented scope).

## Lint and synthesis

`verilator --lint-only -Wall`; yosys `check -assert` synthesis with
`-noabc` (abc mapping of the 16×16 array does not converge in
practical time — documented in the script).
