# AM29528 digital specification

Primary provenance: AMD **Am29526 • Am29527 / Am29528 • Am29529** datasheet
(*1985 Bipolar Microprocessor Logic and Interface Data Book*, pp. 7-64..7-67,
Order # `05404`). Shares the parameterized combinational LUT implementation
[`amd_am29526`](../../am29526/spec/spec.md) with parameters
`IS_COS = 1'b1`, `IS_LSB = 1'b0`.

## Function variant

- **Output byte:** `-cos(theta) MS byte [15:8]` in Q15 signed two's-complement format for
  $\theta = A \cdot \pi / 2048$, $0 \le A < 2048$.
- **Output enable:** `f_oe_o = (~e1_n_i) & e2_i & e3_i`.
- Inherits the datasheet p. 7-67 header-swap erratum and Q15 rounding ledger
  documented in [`am29526/spec/spec.md`](../../am29526/spec/spec.md).
