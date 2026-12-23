# Yamaha YM3812 (OPL2) Specification

Canonical issue: `hevangel/ai_hw_engineer#509` (transferred from `hevangel/ai_engineer#124`).

## 1. Overview

The **Yamaha YM3812** (FM Operator Type-L II, **OPL2**) is a 2-operator, 9-channel FM sound synthesizer IC introduced by Yamaha in 1985 and deployed on the AdLib Music Synthesizer Card (1987) and Creative Sound Blaster 1.0 / 1.5 / 2.0 (1989–1991).

This design implements the complete digital core of the YM3812 and the digital encoding profile of its companion **YM3014B** floating-point serial DAC:

- 8-bit CPU bus interface (`A0`, `CS#`, `RD#`, `WR#`, `IC#`, `IRQ#`)
- Two programmable 8-bit hardware timers (Timer 1: 80 µs / 288 ΦM; Timer 2: 320 µs / 1152 ΦM) with independent masks and IRQ reset
- 9 FM channels (18 time-multiplexed operators) or 6 FM channels + 5 percussion rhythm instruments (BD, SD, TOM, TC, HH)
- 4 selectable waveforms (full sine, half-rectified sine, absolute sine, quarter-sine pulse) gated by `0x01[5]`
- Log-sine and exponential lookup tables (exact 256-entry Yamaha ROM tables)
- Per-operator ADSR envelope generator with KSR, KSL, TL, AM (tremolo), and EGT (sustaining/percussive)
- Per-operator phase generator with MULT, F-Number, Block, VIB (vibrato), and 2-sample operator-0 feedback
- 23-bit LFSR noise generator and rhythm phase-mixing logic
- 16-bit signed linear PCM sample output at `ΦM / 72` (~49,716 Hz at 3.579545 MHz) plus YM3014B 10-bit mantissa + 3-bit exponent floating-point word and serial DAC pins (`MO`, `SH`, `SY`)

## 2. Primary Reference Sources

1. Yamaha Corporation, *YM3812 FM Operator Type-L II (OPL2) Application Manual* (1985 / 1987).
2. Yamaha Corporation, *YM3014B D/A Converter Data Sheet* (13-bit floating-point serial DAC: 10-bit mantissa, 3-bit exponent).
3. Vladimir Arnost, *Programmer's Guide to Yamaha YMF 262/OPL3 FM Music Synthesizer* (1994) — OPL2 backward-compatibility register and timing notes.
4. Independent verification oracle: clean-room Python reference model derived strictly from the Yamaha Application Manual tables (`scripts/ym3812_oracle.py`), plus cross-checked against authentic AdLib `.DRO` / register-stream captures and standard AdLib detection sequences.

## 3. Pin and Signal Interface (`yamaha_ym3812`)

Single synchronous clock domain `clk` with active-low synchronous reset `rst_n` and master-clock enable `osc_ce_i` (representing each 3.579545 MHz ΦM cycle).

| Port | Dir | Width | Description |
|---|---|---:|---|
| `clk` | in | 1 | System clock (must be >= ΦM rate) |
| `rst_n` | in | 1 | Synchronous power-on reset (active low) |
| `osc_ce_i` | in | 1 | Master clock ΦM enable (3.579545 MHz nominal) |
| `ic_n_i` | in | 1 | Initial Clear (active low, synchronous reset of chip state) |
| `cs_n_i` | in | 1 | Chip Select (active low) |
| `rd_n_i` | in | 1 | Read strobe (active low) |
| `wr_n_i` | in | 1 | Write strobe (active low) |
| `a0_i` | in | 1 | Register select: `0` = Address write / Status read; `1` = Data write |
| `d_i` | in | 8 | Data bus input |
| `d_o` | out | 8 | Data bus output (Status register when `A0=0`) |
| `d_oe_o` | out | 1 | Data bus output enable (`!cs_n_i && !rd_n_i`) |
| `irq_n_o` | out | 1 | Interrupt request (active low, `!(status[7])`) |
| `sample_o` | out | 16 | Signed 16-bit linear PCM audio sample |
| `sample_valid_o` | out | 1 | 1-cycle pulse every 72 `osc_ce_i` ticks (~49,716 Hz) |
| `dac_mant_o` | out | 10 | YM3014B 10-bit mantissa (offset-binary per YM3014B frame) |
| `dac_exp_o` | out | 3 | YM3014B 3-bit exponent (`0..7`) |
| `dac_mo_o` | out | 1 | YM3014B serial data output |
| `dac_sh_o` | out | 1 | YM3014B sample-and-hold strobe |
| `dac_sy_o` | out | 1 | YM3014B serial sync/clock output |

## 4. Register Map

### 4.1 Status Register (`A0 = 0`, Read)

| Bit | Name | Description |
|---:|---|---|
| 7 | `IRQ` | `1` when `(FT1 && !MT1) || (FT2 && !MT2)` |
| 6 | `FT1` | Timer 1 overflow flag (cleared by `IRQ_RST` or `MT1=1`) |
| 5 | `FT2` | Timer 2 overflow flag (cleared by `IRQ_RST` or `MT2=1`) |
| 4:0 | `0` | Always reads `5'b00000` on YM3812 |

### 4.2 Control & Global Registers (`A0 = 1`, Write after Address Latch at `A0 = 0`)

- `0x01`: `[5]` `WSE` (Waveform Select Enable; `0` forces sine wave 0), `[4:0]` LSI test bits (latched, test modes not modeled).
- `0x02`: `T1[7:0]` — Timer 1 reload preset (80 µs / 288 ΦM per count).
- `0x03`: `T2[7:0]` — Timer 2 reload preset (320 µs / 1152 ΦM per count).
- `0x04`: Timer Control:
  - `[7]` `IRQ_RST`: if `1`, clears `FT1`, `FT2`, and `IRQ`; bits `[6:0]` are ignored during an `IRQ_RST=1` write.
  - `[6]` `MT1`: Timer 1 mask (`1` masks and clears `FT1`).
  - `[5]` `MT2`: Timer 2 mask (`1` masks and clears `FT2`).
  - `[1]` `ST2`: Timer 2 start (`0->1` reloads counter from `0x03` and enables counting).
  - `[0]` `ST1`: Timer 1 start (`0->1` reloads counter from `0x02` and enables counting).
- `0x08`: `[7]` `CSM` (Composite Sine Mode — triggers all channels on Timer 1 overflow), `[6]` `NOTE_SEL` (selects `FNUM[8]` vs `FNUM[9]` as LSB of key-scale code).
- `0xBD`: `[7]` `DAM` (AM depth 1.0 / 4.8 dB), `[6]` `DVB` (VIB depth 7 / 14 cent), `[5]` `RYT` (rhythm enable), `[4:0]` `BD, SD, TOM, TC, HH` key-on bits.

### 4.3 Operator Registers (18 Operators)

Channel-to-operator slot mapping (`ch 0..8`, `op0` = modulator, `op1` = carrier):

| Channel | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Op 0 offset | `00` | `01` | `02` | `08` | `09` | `0A` | `10` | `11` | `12` |
| Op 1 offset | `03` | `04` | `05` | `0B` | `0C` | `0D` | `13` | `14` | `15` |

- `0x20 + off`: `[7]=AM, [6]=VIB, [5]=EGT, [4]=KSR, [3:0]=MULT`
- `0x40 + off`: `[7:6]=KSL, [5:0]=TL`
- `0x60 + off`: `[7:4]=AR, [3:0]=DR`
- `0x80 + off`: `[7:4]=SL, [3:0]=RR`
- `0xE0 + off`: `[1:0]=WS`

### 4.4 Channel Registers (`ch = 0..8`)

- `0xA0 + ch`: `FNUM[7:0]`
- `0xB0 + ch`: `[5]=KON, [4:2]=BLOCK, [1:0]=FNUM[9:8]`
- `0xC0 + ch`: `[3:1]=FB, [0]=CNT` (`0`=FM, `1`=Additive)

## 5. Companion DAC Profile (YM3014B) and Analog Boundaries

On the original AdLib Music Synthesizer Card and Sound Blaster 1.x/2.0, the YM3812 connects directly to a **Yamaha YM3014B** serial floating-point DAC:

- **Digital conversion:** The 16-bit signed linear sum is clamped to 16 bits and converted to a 3-bit exponent (`0..7`) and 10-bit mantissa (offset-binary) representing 13 bits of effective dynamic range, matching the YM3014B serial frame format (`MO`, `SH`, `SY`).
- **Analog boundary (out of digital RTL scope):** The YM3014B sample-and-hold capacitor, external active low-pass reconstruction filter (~12–16 kHz RC/op-amp network on AdLib), volume potentiometer, and LM386 audio power amplifier are analog stages outside synthesizable digital RTL. Digital audio verification compares exact 16-bit PCM samples and YM3014B mantissa/exponent words.

## 6. Assumption Ledger

| ID | Topic | Assumption / Hardware Decision | Source / Validation |
|---|---|---|---|
| `ASSUMPTION O1` | Bus write wait-time | Address writes (`A0=0`) and data writes (`A0=1`) are accepted on the falling/active edge of `cs_n_i && wr_n_i` without dropping rapid back-to-back writes; hardware requires 12 ΦM / 84 ΦM delays between writes on physical silicon. | Yamaha YM3812 Application Manual §4; verified that standard AdLib drivers wait 6/35 reads of `388h`. |
| `ASSUMPTION O2` | Test register `0x01[4:0]` | Bits `[4:0]` of register `0x01` are latched for completeness, but undocumented LSI silicon test modes are not modeled. | Yamaha YM3812 Application Manual; standard software writes `0x00` or `0x20`. |
| `ASSUMPTION O3` | Status read at `A0=1` | Reading with `A0=1` returns `8'h00` (undocumented/floating bus on physical silicon). | AdLib Programmer's Guide; drivers only poll `A0=0`. |
| `ASSUMPTION O4` | KSL bit ordering | Register `0x40[7:6]` encodes `00=0 dB/oct`, `01=3.0 dB/oct`, `10=1.5 dB/oct`, `11=6.0 dB/oct` (bit-reversed relative to monotonic order, matching Yamaha silicon). | Yamaha YM3812 Application Manual Table 3-4. |
| `ASSUMPTION O5` | CSM key-on pulse | When `0x08[7]=1` and Timer 1 overflows, all 9 channels receive a 1-sample CSM key-on pulse triggering attack without latching `KON`. | Yamaha YM3812 Application Manual §3.6. |
| `ASSUMPTION O6` | Analog output stage | Analog reconstruction filter and amplifier are excluded; digital verification targets exact sample-by-sample PCM and YM3014B floating-point words. | Issue `#509` acceptance criteria. |
