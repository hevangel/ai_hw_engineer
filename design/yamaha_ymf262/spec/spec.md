# Yamaha YMF262 (OPL3) Specification

Related canonical issue: `hevangel/ai_engineer#123`.

## 1. Overview

The **Yamaha YMF262** (FM Operator Type-L III, **OPL3**, 1991) is Yamaha's stereo 18-channel / 36-operator successor to the YM3812 (OPL2), deployed on the **Sound Blaster Pro 2 (CT1600, 1992)** and **Sound Blaster 16 (1992)** alongside the **Yamaha YAC512** stereo floating-point DAC.

This design implements the complete digital core of the YMF262:
- Full **OPL2 backward compatibility** when `0x105[0] == 0` (`NEW=0`)
- **18 FM channels (36 time-multiplexed operators)** across Bank 0 (`0x000..0x0FF`) and Bank 1 (`0x100..0x1FF`)
- **6 four-operator (4-op) FM channel pairs** (`(0,3), (1,4), (2,5), (9,12), (10,13), (11,14)`) with all 4 connection algorithms (`00, 01, 10, 11`) controlled by `0x104[5:0]`
- **8 selectable waveforms (`WS 0..7`)** in OPL3 mode (4 waveforms in OPL2 mode)
- **4-channel stereo output routing** (`CHA` Left, `CHB` Right, `CHC`, `CHD` via `0xC0..0xC8[7:4]`)
- Dual hardware timers (Timer 1: 80 µs = 1152 ΦM; Timer 2: 320 µs = 4608 ΦM at 14.31818 MHz), AM/VIB LFOs, CSM, and 5-voice rhythm percussion (`BD, SD, TOM, TC, HH`)
- Signed 16-bit stereo PCM output (`sample_l_o`, `sample_r_o`, `sample_valid_o` every 288 ΦM cycles = 49,715.90 Hz) plus YAC512-compatible stereo floating-point DAC mantissa/exponent outputs

## 2. Primary Reference Sources

1. Yamaha Corporation, *YMF262 FM Operator Type-L III (OPL3) LSI Manual* (1991).
2. Yamaha Corporation, *YAC512 Floating-Point 2-Channel D/A Converter Data Sheet*.
3. Vladimir Arnost, *Programmer's Guide to Yamaha YMF 262/OPL3 FM Music Synthesizer* (1994).

## 3. Pin and Signal Interface (`yamaha_ymf262`)

| Port | Dir | Width | Description |
|---|---|---:|---|
| `clk` | in | 1 | System clock |
| `rst_n` | in | 1 | Synchronous active-low reset |
| `osc_ce_i` | in | 1 | Master clock ΦM enable (14.31818 MHz nominal) |
| `ic_n_i` | in | 1 | Initial Clear (active low) |
| `cs_n_i` | in | 1 | Chip select (active low) |
| `rd_n_i` | in | 1 | Read strobe (active low) |
| `wr_n_i` | in | 1 | Write strobe (active low) |
| `a_i` | in | 2 | `00`=Bank0 Addr/Status, `01`=Bank0 Data, `10`=Bank1 Addr, `11`=Bank1 Data |
| `d_i` | in | 8 | Data bus input |
| `d_o` | out | 8 | Data bus output (Status register when `a_i == 2'b00`) |
| `d_oe_o` | out | 1 | Data bus output enable (`!cs_n_i && !rd_n_i`) |
| `irq_n_o` | out | 1 | Interrupt request (active low) |
| `sample_l_o` | out | 16 | Signed 16-bit Left PCM sample (`CHA`) |
| `sample_r_o` | out | 16 | Signed 16-bit Right PCM sample (`CHB`) |
| `sample_valid_o` | out | 1 | 1-cycle pulse every 288 `osc_ce_i` ticks (~49,716 Hz) |
| `dac_mant_l_o` | out | 10 | YAC512 Left 10-bit mantissa |
| `dac_exp_l_o` | out | 3 | YAC512 Left 3-bit exponent |
| `dac_mant_r_o` | out | 10 | YAC512 Right 10-bit mantissa |
| `dac_exp_r_o` | out | 3 | YAC512 Right 3-bit exponent |

## 4. Assumption Ledger

| ID | Topic | Assumption / Hardware Decision | Source / Validation |
|---|---|---|---|
| `ASSUMPTION P1` | Status read | Reading `a_i == 2'b00` returns `{IRQ, FT1, FT2, 5'b00000}` (matching OPL3 hardware; OPL3 detection distinguishes from OPL2 via register `0x105` / channel stereo / dual bank). | Yamaha YMF262 Manual §3. |
| `ASSUMPTION P2` | 4-op channel pairing | When `NEW=1` and `conn_sel[p]=1`, channel pair `(A, B)` executes all 4 algorithms (`{CNT_A, CNT_B}` = `00, 01, 10, 11`) using Channel A's `FNUM`/`BLOCK`/`KON` and Channel B's stereo routing (`CHA`/`CHB`). | Yamaha YMF262 Manual §3.4. |
| `ASSUMPTION P3` | Waveform 7 (derived exp) | Waveform 7 computes `idx = p[9] ? ((~p[8:0]) << 3) : (p[8:0] << 3)` directly into the exponential attenuator, matching Yamaha OPL3 silicon. | Yamaha YMF262 Manual Fig. 3-5. |
| `ASSUMPTION P4` | YAC512 analog boundary | YAC512 sample-and-hold and external stereo reconstruction op-amps are analog stages outside digital RTL scope; exact 16-bit stereo PCM and YAC512 mantissa/exponent words are verified. | Issue `#123` digital boundary. |
