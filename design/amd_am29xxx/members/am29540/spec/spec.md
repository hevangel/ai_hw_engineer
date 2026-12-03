# AMD Am29540 — Programmable FFT Address Sequencer Specification

## 1. Purpose and Historical Context

The **AMD Am29540** (**first documented: 1985**; the exact introduction month/year is not established from sources on hand, earlier data books are not available here; AMD Publication Order `# 03567C`, 1985 Bipolar Microprocessor Logic and Interface Data Book pp. 7-69..7-96, and Order `# 03567D`, 1986 Array Processing & DSP Handbook) is a 40-pin bipolar 16-bit FFT address sequencer. It eliminates external address PROMs and SSI/MSI counters by generating all data, alternate (non-in-place), coefficient, shading, and real-valued-input (RVI / Bergland) addresses plus loop termination flags (`IT COMP`, `FFT COMP`, `EVEN/ODD (KNZ/KZ)`) for power-of-two FFT transforms from `N = 2` to `N = 65,536` points.

## 2. Pin Interface (`amd_am29540`)

No external asynchronous reset pin exists on the physical 40-pin DIP; internal registers are initialized via `I1, I0 = 2'b01` (`RESET`) or `2'b10` (`RESET/LOAD`), and transparent latches track `TSEL#/TSTRB#` and `SEL#/STRB#`.

| Signal | Dir | Width | Pin Function | Notes |
| --- | --- | --- | --- | --- |
| `cp_i` | In | 1 | Clock (`CP`) | Positive-edge clock for butterfly counters and offset register (`HOLD`, `RESET`, `RESET/LOAD`, `COUNT`). |
| `i1_i`, `i0_i` | In | 2 | Instruction (`I1, I0`) | `00` = HOLD, `01` = RESET (`offset <= 0`, counters `<= 0`), `10` = RESET/LOAD (`offset <= a_i`, counters `<= 0`), `11` = COUNT (advance butterfly/stage). |
| `tl_i` | In | 4 | Transform Length (`TL3..0`) | Selects `N = 2^(tl_q + 1)` points (`m = tl_q + 1` in `1..16`, `N = 2..65536`). |
| `tsel_n_i` | In | 1 | TL Latch Select (`TSEL#`) | Active-LOW ANDed with `tstrb_n_i`. |
| `tstrb_n_i` | In | 1 | TL Latch Strobe (`TSTRB#`) | When `tsel_n_i == 0 && tstrb_n_i == 0`, TL latch is transparent. |
| `radix4_n2_i` | In | 1 | Radix 4 / 2# (`RADIX 4/2`) | `1` = Radix-4, `0` = Radix-2. |
| `psd_n_i` | In | 1 | Pre-Shuffled / Normal (`PSD#`) | Order `# 03567C` pin `PSD`: `1` = Normal-order input / Digit-reversed output (in-place); `0` = Digit-reversed input / Normal-order output (in-place). (Note: input pin carries direct `PSD` logic sense; net symbol `psd_n_i` preserves datasheet port name while holding direct `PSD` polarity where `1` = Normal-in/Bitrev-out and `0` = Bitrev-in/Normal-out.) |
| `dit_ndif_i` | In | 1 | DIT / DIF# (`DIT/DIF#`) | `1` = Decimation-In-Time (DIT), `0` = Decimation-In-Frequency (DIF). |
| `sel_n_i` | In | 1 | Control Latch Select (`SEL#`) | Active-LOW ANDed with `strb_n_i`. |
| `strb_n_i` | In | 1 | Control Latch Strobe (`STRB#`) | When `sel_n_i == 0 && strb_n_i == 0`, control latch (`radix4_q`, `psd_q`, `dit_q`) is transparent. |
| `as_i` | In | 4 | Address Select (`AS3..0`) | Combinational multiplexer selecting `0..3` (`ADR1..4`), `4..7` (`ALT.ADR1..4`), `8..10` (`CONST1..3`), `11` (`CONST1.S`), `12..15` (`RVI.ADR1..4`). |
| `oe_i` | In | 1 | Output Enable (`OE#`) | Active-LOW 3-state enable (`a_oe_o = ~oe_i`). External offset `a_i` is driven by host when `oe_i == 1` (`RESET/LOAD`). Note `03567C` p. 7-72: `OE` does NOT auto-tristate during `RESET/LOAD`. |
| `a_i` | In | 16 | Offset Bus Input (`A15..0` in) | Sampled on `cp_i` rising edge when `{i1_i, i0_i} == 2'b10` (`RESET/LOAD`). |
| `a_o` | Out | 16 | Address Output (`A15..0` out) | Split 3-state pad output: unused upper bits `[15:m]` carry `offset_q[15:m]` on data addresses (`AS=0..7, 12..15`), never on coefficient addresses (`AS=8..11`). |
| `a_oe_o` | Out | 1 | Output Driver Enable | `~oe_i`. |
| `it_comp_o` | Out | 1 | Iteration Complete (`IT COMP`) | HIGH on the last butterfly of the current column/pass. |
| `fft_comp_o` | Out | 1 | FFT Complete (`FFT COMP`) | HIGH on the last butterfly of the final column/pass. |
| `even_odd_o` | Out | 1 | `EVEN/ODD (KNZ/KZ)` | When `as_i[3:2] == 2'b11` (RVI `AS=12..15`): `KNZ/KZ` (`0` when `k_rvi == 0`, `1` when `k_rvi != 0`). Otherwise: `EVEN/ODD` (toggles each column, HIGH on the final column). |

## 3. Functional Contract

### 3.1 Counters & Instruction Set (`{i1_i, i0_i}`)

Let `m = tl_q + 1` (`1..16`, `N = 2^m`).
- **Complex Radix-2 (`radix4_q == 0`, non-RVI)**:
  - Columns: `num_cols = m` (`col_q` in `0 .. m - 1`).
  - Rows per column: `n_rows = 2^(m - 1)` (`row_q` in `0 .. 2^(m - 1) - 1`).
- **Complex Radix-4 (`radix4_q == 1`)**:
  - Stages of 4-point butterflies: `m4 = (m >= 2) ? (m >> 1) : 1`, `num_cols = m4`, `n_rows = 4^(m4 - 1)` (`row_q` in `0 .. 2^(2*m4 - 2) - 1`).
- **Real-Valued Input / Bergland RVI (`radix4_q == 0`, `rvi_active`)**:
  - `rvi_sticky_q` latches HIGH on `cp_i` when `as_i[3:2] == 2'b11` (and clears on `RESET` / `RESET/LOAD`); `rvi_active = rvi_sticky_q || (as_i[3:2] == 2'b11)`.
  - Stages: `c = (dit_q) ? col_q : (m - 1 - col_q)` (`0 .. m - 1`).
  - For `c >= 2`, `g_bits = m - 1 - c`, `G = 1 << g_bits`, `g = row_q & (G - 1)`, `p = row_q >> g_bits`. When `p >= 2` and `g == G - 1`, `COUNT` advances `row_q` by `1 + G` (skipping odd `p[0] = 1` pairs handled simultaneously by the 4-address `k != 0` Bergland butterfly), matching total butterfly counts `4` (`N=4`), `11` (`N=8`), `27` (`N=16`), `63` (`N=32`), `143` (`N=64`).

On `posedge cp_i`:
- `2'b00` (`HOLD`): retain `col_q`, `row_q`, `offset_q`.
- `2'b01` (`RESET`): `col_q <= 0`, `row_q <= 0`, `offset_q <= 16'h0000`, `rvi_sticky_q <= 0`.
- `2'b10` (`RESET/LOAD`): `col_q <= 0`, `row_q <= 0`, `offset_q <= a_i`, `rvi_sticky_q <= 0`.
- `2'b11` (`COUNT`): advance `(col_q, row_q)`; wrap `(row_q + step >= n_rows)` -> `row_q <= 0`, `col_q <= (col_q == last_col) ? 0 : col_q + 1`.

### 3.2 Address Generation (`AS = 0..15`)

All data addresses apply `base_mask`: for effective address width `eff_m` (`m` in R2/RVI, `2*m4` in R4), low bits `[eff_m-1:0]` carry the generated point index and upper bits `[15:eff_m]` carry `offset_q[15:eff_m]`. Coefficient addresses (`AS=8..11`) NEVER incorporate `offset_q`.

1. **`ADR1..4` (`AS = 0..3`) — In-Place & Stockham Conjugate Read/Write**:
   - **Radix-2** (`q = as_i[0]`): bit insertion `insert_bit(row_q, p_bit, q)`, where `p_bit = psd_q ? (m - 1 - col_q) : col_q`. (`AS=2,3` mirror `AS=0,1` via `q = as_i[0]`).
   - **Radix-4** (`q = as_i[1:0]`): 2-bit digit insertion `insert_2bits(row_q, p_dig, q)`, where `p_dig = psd_q ? (m4 - 1 - col_q) : col_q`.
2. **`ALT.ADR1..4` (`AS = 4..7`) — Non-In-Place Normal-Order Partner**:
   - **Radix-2** (`q = as_i[0]`): `ALT.ADR(q) = {q, row_q[m-2:0]}` (`row_q + q * (N/2)`). Pairs with `ADR` in Stockham DIF (`DIT=0, PSD=1`: read `ADR`, write `ALT.ADR`) and Stockham DIT (`DIT=1, PSD=0`: read `ALT.ADR`, write `ADR`) for natural-in / natural-out order.
   - **Radix-4** (`q = as_i[1:0]`): `ALT.ADR(q) = {q, row_q[2*m4-3:0]}` (`row_q + q * (N/4)`). Pairs identically with `ADR` in Radix-4 non-in-place DIF (`DIT=0, PSD=1`) and DIT (`DIT=1, PSD=0`).
3. **`CONST1..3` (`AS = 8..10`) — Complex Twiddle Angle Addresses**:
   - **Radix-2 (non-RVI)**: base index `k_r2` (`m - 1` bits) placed at `A[15 : 16-m]` (`k_r2 << (16 - m)`, so the angle is `2*pi*k_r2/N`; `k_r2 < N/2` keeps `A15 = 0`):
     - `(DIT=0, PSD=1)`: `(row_q << col_q) & ((1 << (m - 1)) - 1)`
     - `(DIT=0, PSD=0)`: `bitrev(row_q >> col_q, m - 1 - col_q) << col_q`
     - `(DIT=1, PSD=0)`: `(row_q & ((1 << col_q) - 1)) << (m - 1 - col_q)`
     - `(DIT=1, PSD=1)`: `bitrev(row_q >> (m - 1 - col_q), col_q) << (m - 1 - col_q)`
   - **Radix-2 (RVI, `rvi_active`)**: `k_rvi` from Bergland `table31(c-1)[p >> 1] << (m - 1 - c)` (`0` when `KNZ == 0`), placed at `k_rvi << (16 - m)` (`A15 = 0`).
   - **Radix-4**: base `m`-bit index `k_r4` (analogous digit shifts/digit-reversals for `(DIT, PSD)`): `CONST1..3` = `1*k_r4`, `2*k_r4`, `3*k_r4` modulo `N`, placed at `A[15 : 16 - 2*m4]` (`k_s << (16 - 2*m4)`, using `A15` for angles up to `3*pi/2`).
4. **`CONST1.S` (`AS = 11`) — Shading Window Inverted Constant Address**:
   - `{const1[15], ~const1[14:0]}`: preserves `A15` (`0` in R2) and bitwise-inverts `[14:0]` so a cosine table covering `[0, pi)` yields `cos(pi - theta - step) = cos(theta + pi - step)` for second-half (`B = n + N/2`) symmetric Hann/Hamming shading on pass 1.
5. **`RVI.ADR1..4` (`AS = 12..15`) — Bergland Real-Valued-Input Addresses**:
   - Stage index `c = dit_q ? col_q : (m - 1 - col_q)`.
   - `c == 0`: `RVI.ADR1 = row_q`, `RVI.ADR2 = row_q + N/2` (`AS=14,15` mirror `12,13`), `k_rvi = 0` (`KNZ/KZ = 0`).
   - `c >= 1`: `g = row_q & (G - 1)`, `p = row_q >> (m - 1 - c)`, `base = g + (p << (m - c))`.
     - If `p < 2`: `RVI.ADR1 = base`, `RVI.ADR2 = base + G` (`AS=14,15` mirror `12,13`), `k_rvi = 0` (`KNZ/KZ = 0`).
     - If `p >= 2`: `RVI.ADR1..4 = base + q * G` (`q = as_i[1:0]`), `k_rvi != 0` (`KNZ/KZ = 1`).
     - Forward RVI (`DIT=1, PSD=1`) reads `(RVI1, RVI3)` / `(RVI2, RVI4)` and writes `(RVI1, RVI2)` / `(RVI3, RVI4)`; inverse RVI (`DIT=0, PSD=0`) reverses this and produces normal-order real output.

## 4. Explicit Assumption Ledger (`ASSUMPTION:`)

1. **`ASSUMPTION` — `CONST1.S` (`AS=11`) Bit-15 Handling**: Order `# 03567C` and Handbook microcode comments define `CONST1.S` as "inverted constant address 1 for shading" (`array_hb.txt` line 20600) without an explicit bit-by-bit equation for `A15`. This implementation preserves `const1[15]` (`0` in R2) and bitwise-inverts `[14:0]`, which maps `[0, pi)` to `(pi, 0]` (`cos(pi - theta) = -cos(theta) = cos(theta + pi)`) required for second-half raised-cosine/Hann windowing in a `[0, pi)` PROM/Am29528 table.
2. **`ASSUMPTION` — Odd/Minimal `TL` in Radix-4 and RVI**: Order `# 03567C` specifies Radix-4 for power-of-four sizes (`N = 4^k`, odd `tl_q`) and RVI for `N >= 4` (`m >= 2`). If even `tl_q >= 2` is selected in Radix-4, the core runs `m4 = m >> 1` stages over `2*m4` bits; if `tl_q == 0` (`N=2`) is selected in Radix-4 or RVI, `n_rows = 1`, `num_cols = 1` (`0` skips) so flags still terminate cleanly without hanging.
3. **`ASSUMPTION` — RVI Counter Mode Detection**: `Am29540` exposes no dedicated RVI pin; Order `# 03567C` indicates RVI is invoked via `(DIT=1, PSD=1)` or `(DIT=0, PSD=0)` when `AS = 12..15`. Because Stage `>= 2` 4-address Bergland butterflies consume two pair slots (`p[0]` skipped), `rvi_sticky_q` latches on `cp_i` whenever `as_i[3:2] == 2'b11` (and clears on `RESET` / `RESET/LOAD`), and `rvi_active = rvi_sticky_q || (as_i[3:2] == 2'b11)` gates the RVI `1+G` row skip and `CONST1` Bergland `k_rvi` table so both complex R2 and Bergland RVI work cleanly under the exact 40-pin interface.
4. **`ASSUMPTION` — Unused `AS=2..3` in Radix-2 and `AS=14..15` when `KNZ=0`**: When only two operands exist (`R2` or `k_rvi == 0`), upper pair selects (`AS[1]=1`) mirror `AS[0]` (`ADR1/ADR2` or `RVI.ADR1/ADR2`) cleanly.
5. **`ASSUMPTION` — Asynchronous Transparent Latch Formal Sampling**: In `verilator`/synthesis, `always_latch` implements true level-sensitive transparent latches (`TSEL#/TSTRB#`, `SEL#/STRB#`). In SymbiYosys formal verification, `multiclock` / `clk2fflogic` models asynchronous latch capture aligned to formal steps alongside `posedge cp_i`.
6. **`ASSUMPTION` — Formal Clock Environment**: under `clk2fflogic`, `formal/amd_am29540_props.sv` assumes `cp_i` toggles every `$global_clock` step. This environment assumption prevents the solver from stalling the clock while the induction proof is in progress. It does not constrain the RTL. Simulation still exercises arbitrary `HOLD` sequences.
