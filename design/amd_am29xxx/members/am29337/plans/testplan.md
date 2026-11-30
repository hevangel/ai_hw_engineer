# Am29337 test plan

## Lockstep simulation (primary gate)

Driver walks the generated vector stream; outputs are checked with the
pre-edge limit registers, then CP pulses commit the enabled loads.

Coverage:

1. Table 1's four carry rows and Table 2's sixteen region rows in both
   compare modes (directed boundary values: D below L, D = L, inside,
   D = U, above U).
2. Region sweeps around explicitly loaded windows (0x1000-0x2000 and
   the wrap-case 0xF000-0x7000) with all eight boundary/special D
   values (0x0000, 0xFFFF, 0x8000, 0x7FFF included) x all CI
   combinations x all ENL/ENU/edge combinations.
3. ENL/ENU behavior: lower-only load, upper-only load, hold, both
   load, at the CP edge.
4. Random sweep: 30,000 seeded rows with interleaved limit reloads
   across the full pin space.
5. The Figure 1 two-slice 32-bit cascade is verified in the oracle
   check-table against true 32-bit signed/unsigned comparisons
   (documented scope: board wiring is Figure 1, not device behavior).

## Formal (SymbiYosys)

- bmc depth 12 (smtbmc z3): the limit-register commit contract
  ($past-sampled active-HIGH enables) and the combinational contracts
  (Table 1 carry semantics, signed mux, OOB gate) against independently
  recomputed comparisons; prove by k-induction; cover reaches every
  Table 1 row, both compare modes, all four region outcomes including
  the impossible combination, and the enable combinations.

## Lint and synthesis

`verilator --lint-only -Wall`; yosys `check -assert` synthesis.
