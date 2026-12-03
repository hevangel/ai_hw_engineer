# Am29526 / Am29527 / Am29528 / Am29529 digital specification

Primary functional contract: AMD **Am29526 • Am29527 / Am29528 • Am29529**
datasheet (*1985 Bipolar Microprocessor Logic and Interface Data Book*,
pp. 7-64..7-67, Order # `05404`, diagrams `ABL-006`..`ABL-012`), plus the
1986 *Am29500 Family Handbook* (p. 134) and *Array Processing Handbook* (p. 135).
Purely combinational (no clock or reset pins).

All four parts share an 11-bit address input `A10..A0` (unsigned `0..2047`)
and three-state output enable logic (`E1#` active LOW, `E2` active HIGH,
`E3` active HIGH -> enabled iff `~e1_n_i & e2_i & e3_i`) driving an 8-bit
data output port `F7..F0`:

$$\theta = \frac{A \cdot \pi}{2048}, \qquad 0 \le \theta < \pi$$

The 16-bit signed fractional two's-complement format (`Q15`, weight `-2^0` at
bit 15 and `2^-15` at bit 0) represents `[-1.0, +1.0)` (`[-32768, +32767]`),
so AMD implements **`-sin(θ)`** and **`-cos(θ)`** ("As this format does
not allow for the representation of +1 the functions generated are -sin θ
and -cos θ. In this way the output values are restricted to the range
-1 <= f(θ) < +1 which is representable", p. 7-64):

- **Am29526 (`IS_COS=0, IS_LSB=0`, #237)**: Most Significant Byte `[15:8]` of `-sin(θ)`
- **Am29527 (`IS_COS=0, IS_LSB=1`, #238)**: Least Significant Byte `[7:0]` of `-sin(θ)`
- **Am29528 (`IS_COS=1, IS_LSB=0`, #239)**: Most Significant Byte `[15:8]` of `-cos(θ)`
- **Am29529 (`IS_COS=1, IS_LSB=1`, #240)**: Least Significant Byte `[7:0]` of `-cos(θ)`

## Pin interface (`ABL-008`)

| Signal | Dir | Width | Description |
| --- | --- | --- | --- |
| `a_i` (`A10..A0`) | I | 11 | Angle index `0..2047` (`θ = a_i * π / 2048`) |
| `e1_n_i` (`E1#`) | I | 1 | Active-LOW output enable (`0` enables) |
| `e2_i`, `e3_i` (`E2, E3`) | I | 1+1 | Active-HIGH output enables (`1` enables) |
| `f_o`, `f_oe_o` (`F7..F0`) | O | 8, 1 | Pad-split byte output and `(~e1_n_i) & e2_i & e3_i` enable |

## Datasheet errata ledger

- **Table 1 / Table 2 header swap & typo on p. 7-67:** In the 1985 Bipolar
  Data Book (p. 7-67), `TABLE 1. -COS(θ) TABLE` and `TABLE 2. -SIN(θ) TABLE`
  transposed the device part-number column headers (`Am29526/27` printed over
  the `-cos` values and `Am29528/29` printed over the `-sin` values), and
  row 0 of Table 1 misprinted `8000` (`-1.000000`) as `1000` (whereas
  Figure 2 on the same page shows `1.000000000000000 = 0x8000 = -1.0`).
  Three independent sections in the same book — the Functional Index (p. 11:
  `Am29526 Sine Generator - MSB`, `Am29527 Sine Generator - LSB`, `Am29528`
  Cosine), Product Preview (p. 38), and Functional Description (p. 7-64) —
  unanimously confirm `Am29526/27 = -sin(θ)` and `Am29528/29 = -cos(θ)`.

## Assumption ledger

- **ASSUMPTION (Q15 rounding):** The ROM entries use round-to-nearest integer
  `clamp(-32768, 32767, round(-func(A * π / 2048) * 32768))` converted to
  16-bit two's complement. Every numerical sample point in Tables 1 & 2 on
  p. 7-67 matches bit-for-bit (`0x0000, 0xA57E, 0x8000, 0xA57E, 0xFFCE` for
  `-sin`; `0x8000, 0xA57E, 0x0000, 0x5A82, 0x7FFF` for `-cos`).

## Model scope

- Combinational ROM + 3-enable three-state output gate (`f_oe_o`), no AC
  propagation delay (`tPLH/tPHL 50 ns max`).
