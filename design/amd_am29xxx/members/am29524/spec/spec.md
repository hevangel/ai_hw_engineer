# Am29524 / Am29525 digital specification

Primary provenance: AMD **Am29524/Am29525** one-page PRELIMINARY chapter
(*1986 Array Processing and Digital Signal Processing Handbook*, PDF page
139, handbook page 134, **Order # 07593A** — block diagrams `BD006030`
[Am29524] and `BD006020` [Am29525]), supplemented by the instruction-control
encoding established in the **Am29520/29521** sibling chapter
(**Order # 03569A**). No reset pin.

Both parts are 8-bit wide pipeline register arrays arranged as two
positive-edge-triggered shift-register stacks (`A` and `B`) that may
operate independently or cascade (`A_last -> B0`) to form a single long
pipeline, plus a 16-to-1 combinational output multiplexer (`S3..S0`)
driving an active-LOW three-state output port (`OE# -> Y0..Y7`):

- **Am29524 (`BD006030`, `VARIANT_9525 = 0`)**: Dual 7-deep or single
  14-deep pipeline (`A0..A6`, `B0..B6`, 14 bytes = 112 flip-flops). The
  16-to-1 output MUX exposes all 14 registers plus two fixed sources:
  all-zero byte (`Zero = 8'h00`) and direct input feedthrough (`D0..D7`).
- **Am29525 (`BD006020`, `VARIANT_9525 = 1`)**: Dual 8-deep or single
  16-deep pipeline (`A0..A7`, `B0..B7`, 16 bytes = 128 flip-flops). The
  16-to-1 output MUX exposes all 16 registers (`A0..A7`, `B0..B7`).

## Pin interface

| Signal | Dir | Width | Description |
| --- | --- | --- | --- |
| `clk_i` (`CLK`) | I | 1 | Positive-edge clock for both `A` and `B` shift stacks |
| `d_i` (`D0-D7`) | I | 8 | Data byte input (`A0` input, cascade MUX `B0` source, Am29524 feedthrough) |
| `i1_i`, `i0_i` (`I1, I0`) | I | 1+1 | Microinstruction control inputs |
| `s3_i..s0_i` (`S3..S0`) | I | 4×1 | 16:1 output multiplexer select |
| `oe_i` (`OE#`) | I | 1 | Active-LOW output enable (`y_oe_o = ~oe_i`; internal shifts unaffected) |
| `y_o`, `y_oe_o` (`Y0-Y7`) | O | 8, 1 | Pad-split three-state output bus |

## Instruction control (committed at rising `CLK`)

| `I1` | `I0` | Am29524 (`DEPTH=7`) | Am29525 (`DEPTH=8`) |
| --- | --- | --- | --- |
| `0` | `0` | Single 14-deep cascade push: `A0<-D`, `Ak<-A(k-1)` (`k=1..6`), `B0<-A6`, `Bk<-B(k-1)` (`k=1..6`) | Single 16-deep cascade push: `A0<-D`, `Ak<-A(k-1)` (`k=1..7`), `B0<-A7`, `Bk<-B(k-1)` (`k=1..7`) |
| `0` | `1` | Shift/load B stack: `B0<-D`, `Bk<-B(k-1)` (`k=1..6`); A stack holds | Shift/load B stack: `B0<-D`, `Bk<-B(k-1)` (`k=1..7`); A stack holds |
| `1` | `0` | Shift/load A stack: `A0<-D`, `Ak<-A(k-1)` (`k=1..6`); B stack holds | Shift/load A stack: `A0<-D`, `Ak<-A(k-1)` (`k=1..7`); B stack holds |
| `1` | `1` | Hold (all registers unchanged) | Hold (all registers unchanged) |

## Output multiplexer select (`{S3, S2, S1, S0}`, combinational)

| `S3..S0` | Am29524 (`BD006030`) | Am29525 (`BD006020`) |
| --- | --- | --- |
| `0x0..0x6` | `A0..A6` | `A0..A6` |
| `0x7` | `8'h00` (`Zero`) | `A7` |
| `0x8..0xE` | `B0..B6` | `B0..B6` |
| `0xF` | `D` (feedthrough) | `B7` |

## Assumption ledger

- **ASSUMPTION (Instruction encoding):** Order `# 07593A` is a one-page
  PRELIMINARY sheet that names the operations ("Hold, or shift and load
  instructions", cascade mode, `I0,I1` pins) without printing a binary
  truth table. The model assigns `I1 I0` using the exact Am29520 sibling
  convention: `00` cascade push, `01` shift/load `B` stack, `10` shift/load
  `A` stack, `11` hold.
- **ASSUMPTION (Output MUX ordering):** `07593A` shows the 16 MUX inputs
  in left-to-right diagram order `A0..A6, Zero, B0..B6, [D]` (`BD006030`)
  and `A0..A7, B0..B7` (`BD006020`), without printing a binary `S3..S0`
  table. The model maps `{S3,S2,S1,S0} = 4'd0..4'd15` linearly in that exact
  left-to-right order (`S3` = stack `A`/`B` select, `{S2,S1,S0}` = byte index
  with slot `0111` -> `Zero` and slot `1111` -> `D` on Am29524).
- **ASSUMPTION (Power-up state):** No reset pin exists on the 28-pin package;
  simulation power-up state is modeled as all-zero (`0x00`), while formal
  verification proves k-induction from arbitrary aligned initial state.

## Model scope

- Registers shift/hold synchronously on rising `clk_i`; `y_o`/`y_oe_o` update
  combinationally on `{s3..s0, oe_i, d_i}` and post-edge register values.
- Pad-split `y_o`/`y_oe_o` three-state convention; cycle-accurate at `clk_i`,
  no AC timing delays modeled.
