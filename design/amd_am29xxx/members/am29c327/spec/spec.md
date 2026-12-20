# Am29C327 digital specification

Primary contract: AMD *Am29C327 CMOS Double-Precision Floating-Point Processor* (**Advance Information**, Publication `#09418`, Rev. `B`, Amendment `/0`, Issue Date: `November 1987`), pages `4-133..4-174` of the 1988 *Am29C300/29300 Data Book* ([bitsavers scan](https://bitsavers.trailing-edge.com/components/amd/bitslice/1988_AMD_32-Bit_Microprogrammable_Products_Am29C300_29300_Data_Book.pdf)).

Single-chip 64-bit floating-point and integer processor supporting IEEE 754 (including gradual underflow and trapped modes), DEC `F`/`D`/`G`, and IBM System/370 single/double precision formats, mixed-precision operations, 8 × 65-bit internal register file (`RF7..RF0` + per-entry single/double bit), 3-input `(P * Q) + T` ALU, flow-through plus 1- and 2-stage pipelined operation, 8 input bus demultiplexing modes, `FSEL` 32-bit output multiplexing, and `SLAVE`/`MSERR` fault detection.

## Pin contract

| Pin(s) | Dir | Contract |
| --- | --- | --- |
| `clk_i` | in | System clock (`LOW-to-HIGH` for `R`/`S`/`I`/`F`/`RF`/`Mode`/`Status`; `HIGH-to-LOW` additionally for Temp registers in Single-Cycle Input Modes `M15=0`). |
| `r_i`, `s_i` `[31:0]` | in | Two 32-bit input buses routed into 65-bit `R`/`S` registers through `R-Temp`/`S-Temp` per `M14-M16` (`R_i` also supplies 32-bit `Mode` word on `Load Mode Register`). |
| `sdr_i`, `sds_i` | in | `S/DR`, `S/DS`: `1` = single precision, `0` = double precision for `R`/`S` loads. |
| `enr_n_i`, `ens_n_i` | in | Active-low register enables for `R` (`ENR`) and `S` (`ENS`) registers. |
| `psel_i`, `qsel_i`, `tsel_i` `[3:0]` | in | ALU operand multiplexer selects (`Table 3`: `0`=R, `1`=S, `2..7`=constants `0, 0.5/-1, 1, 2, 3, pi/-2^63`, `8..15`=`RF0..RF7`). |
| `rm_i` `[2:0]` | in | Rounding mode (`RM2..0`: `0`=Nearest IEEE, `1`=-Inf, `2`=+Inf, `3`=Zero, `4`=Nearest DEC, `5`=Away from Zero). |
| `instr_i` `[13:0]` | in | Instruction opcode (`[13:12]` SIP, `[11:10]` SIQ, `[9:8]` SIT, `[7:6]` SIF, `[5]` INT/FP, `[4:0]` Core Opcode). |
| `sdf_i` | in | `S/DF`: output precision (`1` = single, `0` = double). |
| `eni_n_i` | in | Active-low enable latching `{psel, qsel, tsel, rm, instr, sdf}` into the 30-bit Instruction Register on `CLK ↑`. |
| `rfsel_i` `[2:0]`, `enrf_n_i` | in | Register file destination `RF0..RF7` and active-low write enable (`CLK ↑` writes 64-bit ALU result + 1-bit precision). |
| `enf_n_i` | in | Active-low enable for 64-bit `F` output register (ignored when `M17=1` makes `F` transparent). |
| `fsel_i` | in | Output mux select (`1` = MSBs `F[63:32]`, `0` = LSBs `F[31:0]`). |
| `oef_n_i`, `oes_n_i` | in | Active-low output enables for `F0..31` (`f_oe_o`) and `{SIGN, FLAG6..1}` (`flags_oe_o`). |
| `slave_n_i` | in | `SLAVE` active-low (`1` = Master drives outputs; `0` = Slave three-states outputs except `MSERR`). |
| `f_ext_i` `[31:0]`, `flags_ext_i` `[6:0]` | in | External bus sense inputs for `MSERR` pad-split Master/Slave comparison. |
| `f_o` `[31:0]`, `f_oe_o` | out | Multiplexed 32-bit `F` output and driver enable. |
| `flags_o` `[6:0]`, `flags_oe_o` | out | `{SIGN, FLAG6..FLAG1}` (`bit 6`=`SIGN`, `bits 5..0`=`FLAG6..1`) per `Table 6`, and driver enable. |
| `mserr_o` | out | Master/Slave mismatch error (`1` when enabled `f_o != f_ext_i` or `flags_o != flags_ext_i`). |

## Mode Register (`M0..M31`, loaded via `I[4:0] = 11111` on `CLK ↑`)

- `M1..M0`: Primary FP format (`00`=IEEE, `01`=DEC F/D, `10`=DEC F/G, `11`=IBM).
- `M3..M2`: Alternate FP format (`00..11` same encoding, used by `CO 01011`/`01100`).
- `M4`: Saturate enable (`SAT`).
- `M5`: IEEE Affine (`1`) / Projective (`0`) infinity select (`AP`).
- `M6`: IEEE Trap enable (`TRP`, overrides `M4`/`M7` in IEEE mode; ±192 SP / ±1536 DP exponent bias shift).
- `M7`: IEEE Sudden Underflow (`SU`, flush denormalized results to signed zero when `M6=0`).
- `M8`: IBM Significance Mask (`BS`, keep biased exponent on zeroed result).
- `M9`: IBM Underflow Mask (`BU`, normalized result with exponent `e + 128`).
- `M10`: Reserved (`0`).
- `M11`: Integer Multiply Signed (`1`) / Unsigned (`0`).
- `M13..M12`: Integer Multiply Format Adjust (`00`=LSBs, `01`=LSBs<<1, `10`=MSBs, `11`=MSBs<<1).
- `M16..M14`: Eight Input Bus Modes (32b/64b × single/double-cycle × LSW/MSW or R/S first).
- `M17`: `F` register feedthrough transparent enable (`1`=transparent).
- `M18`: Status register feedthrough transparent enable (`1`=transparent).
- `M20..M19`: ALU Pipeline Mode (`0X`=Flow-through, `10`=Single-pipelined all ops, `11`=Double-pipelined MAC / Single-pipelined other ops).
- `M31..M21`: Reserved (`0`).

## Input Modes (`M16..M14`)

- Temp registers `RT_q` (`32`), `ST_q` (`32`) clock unconditionally on **falling clock edges** in Single-Cycle modes (`M15 = 0`: Modes 1, 2, 5, 6) and on **rising clock edges** in Double-Cycle modes (`M15 = 1`: Modes 3, 4, 7, 8).
- Main registers `R_q` (`64 + precision`) and `S_q` (`64 + precision`) capture on rising clock edges when `!enr_n_i` / `!ens_n_i`:
  - `3'd0` (Mode 1, 32b 1-cycle LSW): `R <= {r_i, RT_q}`, `S <= {s_i, ST_q}`.
  - `3'd1` (Mode 2, 32b 1-cycle MSW): `R <= {RT_q, r_i}`, `S <= {ST_q, s_i}`.
  - `3'd2` (Mode 3, 32b 2-cycle LSW): `R <= {r_i, RT_q}`, `S <= {s_i, ST_q}`.
  - `3'd3` (Mode 4, 32b 2-cycle MSW): `R <= {RT_q, r_i}`, `S <= {ST_q, s_i}`.
  - `3'd4` (Mode 5, 64b 1-cycle R first): `R <= {RT_q, ST_q}`, `S <= {r_i, s_i}`.
  - `3'd5` (Mode 6, 64b 1-cycle S first): `R <= {r_i, s_i}`, `S <= {RT_q, ST_q}`.
  - `3'd6` (Mode 7, 64b 2-cycle R first): `R <= {RT_q, ST_q}`, `S <= {r_i, s_i}`.
  - `3'd7` (Mode 8, 64b 2-cycle S first): `R <= {r_i, s_i}`, `S <= {RT_q, ST_q}`.

## Pipelining (`M20..M19`) & `Table 6` Flag Placement

- **Flow-through (`M20=0`)**: combinational ALU from `I_q`, `R_q`, `S_q`, `RF_q`, `mode_q`; captured into `F_q` (`!enf_n_i`), `RF_q[rfsel_i]` (`!enrf_n_i`), `status_q` on `CLK ↑` (or transparent via `M17`/`M18`).
- **Single-pipeline (`M20=1, M19=0`)**: 1-stage internal pipeline register (`pipe1_valid` / result delayed 1 rising `CLK` edge); for MAC `(P*Q)+T`, Stage 1 holds `P*Q` & instruction fields while Stage 2 adds `T` from the *next* instruction cycle (`Figure 2A`, rule 2 p. `4-152`).
- **Double-pipeline (`M20=1, M19=1`)**: non-MAC uses 1 pipeline stage (`Figure 3B`); MAC uses 2 stages (`MULTIPLY -> Stage 1 -> ADD(+next T) -> Stage 2 -> RENORMALIZE`, `Figure 3A` & `Figure 8`).
- **`Table 6` Flags**: matches `c327_t-428.png` (`4-163`), notably `{S, Z, 0, U, V, R, I}` (`X` blank) on MAC `01000` across IEEE/DEC/IBM and `{S, Z, X, 0, V, R, 0}` on DEC `D` single-operand `00000`.

## Assumption ledger

- **ASSUMPTION (power-up / no reset pin)**: The Am29C327 has no reset pin; RTL initializes internal registers (`R_q`, `S_q`, `RT_q`, `ST_q`, `I_q`, `F_q`, `RF_q`, `mode_q`, `status_q`, pipeline stages) to zero at elaboration/simulation start for deterministic simulation; testbenches explicitly initialize `Mode` (`Load Mode Register`), `R`, `S`, and `I` through native pins.
- **ASSUMPTION (`Load Mode Register` timing)**: Page `4-142` states that `Load Mode Register` (`I[4:0]=11111`) loads the 32-bit word appearing on `R0-R31` into the mode register on `CLK ↑`, and page `4-152` states it is not pipelined and takes effect immediately once loaded. In this model, when the latched instruction register `I_q` holds `11111` at `CLK ↑`, `mode_q` captures live `r_i` (`R0-R31` pins per `BD007610`) and outputs zeroed flags (`Table 6`).
- **ASSUMPTION (`Table 6` blank cells vs later `Am29027 Table 11`)**: The November 1987 `Advance Information` `Table 6` (p. `4-163`) leaves bit 5 (`FLAG5`, `X`) blank on `Multiply/accumulate` (`01000`) and bit 4 (`FLAG4`, `U`) blank on `DEC D Non-arithmetic single-operand` (`00000`), whereas the later 1989 `Am29027` datasheet fills them. This model implements `Table 6` (`4-163`) verbatim so the hardware matches its primary datasheet.
- **ASSUMPTION (single-precision 64-bit bus placement)**: On Modes 5–8 (`64-bit` bus modes), callers place 32-bit single-precision FP words on `R` (`bits 63:32`) and 32-bit single-precision integers on `S` (`bits 31:0`), matching the internal 65-bit register layout (`Appendix A`).
- **ASSUMPTION (`PSEL`/`QSEL`/`TSEL` illegal or pipeline violation handling)**: Separating `Load Mode Register` by 1 (`M20=1,M19=0`) or 2 (`M20=1,M19=1`) NOP cycles and following MAC with a dummy MAC per `4-152` is the caller's programming rule; `FSEL`/`OEF`/`OES`/`SLAVE` and `MSERR` follow series pad-split convention (`no internal tri-state`), with electrical AC timing out of scope.
