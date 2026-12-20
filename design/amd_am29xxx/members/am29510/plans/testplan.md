# Am29510 test plan

## Lockstep simulation (primary gate)

Driver walks the generated vector stream (one clock-state tuple per
line; every rising clock edge commits its register; outputs checked
post-edge).

Coverage:

1. All operand-mode combinations (TC and unsigned) with directed
   operand values including ±1, the −2^15 × −2^15 overflow case, and
   max-unsigned products.
2. The 35-bit extension (sign-extend vs zero-fill) and RND with the
   2^15 carry.
3. Every accumulator function: LOAD, ADD, SUBTRACT, and PRELOAD with
   per-section gating (Table 1's OUT/Z/PL rows).
4. The register commit rules: independent CLKX/CLKY/CLKP edges, holds
   (clock held high), the RND control register's CLKX|CLKY OR-gate
   capture (including the negative case).
5. Random sweep: 4,000 seeded rows over the full pin space.
6. The pre-edge control-sampling semantics (an accumulator operation
   coincident with a control-register load uses the OLD control bits)
   were verified on the 12×12 Am29509 sibling by the register-trace
   diff; the same structure is modeled and exercised here.

## Formal (SymbiYosys)

- bmc depth 12, prove (k-induction), cover (smtbmc z3; `clk2fflogic`
  for the derived CLKX|CLKY control-register clock): the commit
  contract as a structural shadow — a copy of the DUT flop structure
  driven by the same clocks and independently recomputed D
  expressions — with register equality asserted continuously
  (always-inductive); the multiply/round/accumulate arithmetic and the
  port-enable contracts asserted against the recomputed reference;
  cover reaches both operand modes, rounding, every accumulator
  function, preload, and the enable combos.

## Lint and synthesis

`verilator --lint-only -Wall`; yosys `check -assert` synthesis with
`-noabc` (abc mapping of the 16×16 array does not converge in
practical time — documented in the script).
