# Philips SAA1099 Programmable Sound Generator Specification

Related canonical issue: `hevangel/ai_engineer#182`.

## 1. Overview

The **Philips SAA1099** (1984) is a 6-voice stereo Programmable Sound Generator (PSG) with dual noise generators and dual hardware envelope generators. Two SAA1099 chips formed the audio engine of the **Creative Music System (C/MS) / Game Blaster (1987)** and were provided as upgrade sockets on the **Sound Blaster 1.0 (1989)**.

## 2. Primary Reference Sources

1. Philips Semiconductors, *SAA1099 Microprocessor Controlled Stereo Sound Generator for Sound Effects and Music Synthesis* Data Sheet (1984 / 1988).
2. Creative Labs, *Game Blaster / Creative Music System Technical Reference* (I/O mapping `220h`/`221h` chip 0, `222h`/`223h` chip 1, 7.15909 MHz clock).

## 3. Pin and Signal Interface (`philips_saa1099`)

| Port | Dir | Width | Description |
|---|---|---:|---|
| `clk` | in | 1 | System clock |
| `rst_n` | in | 1 | Synchronous active-low reset |
| `osc_ce_i` | in | 1 | 7.15909 MHz clock enable (`14.31818 MHz / 2`) |
| `cs_n_i` | in | 1 | Chip select (active low) |
| `wr_n_i` | in | 1 | Write strobe (active low; SAA1099 is write-only) |
| `a0_i` | in | 1 | Register select: **`1` = Address write, `0` = Data write** (opposite of Yamaha OPL) |
| `d_i` | in | 8 | Data bus input |
| `dtack_n_o` | out | 1 | Data transfer acknowledge (active low when `!cs_n_i && !wr_n_i`) |
| `sample_l_o` | out | 16 | Signed 16-bit Left PCM sample |
| `sample_r_o` | out | 16 | Signed 16-bit Right PCM sample |
| `sample_valid_o` | out | 1 | 1-cycle strobe every 144 `osc_ce_i` ticks (~49,716 Hz, rate-matched to OPL2/OPL3) |

## 4. Register Map (5-bit Address Latch `0x00..0x1F`)

- `0x00..0x05`: Channel 0..5 Amplitude (`[7:4]` Right 0..15, `[3:0]` Left 0..15).
- `0x08..0x0D`: Channel 0..5 Frequency (`freq[7:0]`).
- `0x10..0x12`: Channel Octaves (`[6:4]` ch 1/3/5, `[2:0]` ch 0/2/4).
- `0x14`: Frequency Output Enable (`[5:0]` ch 0..5).
- `0x15`: Noise Output Enable (`[5:0]` ch 0..5).
- `0x16`: Noise Generator Control (`[5:4]` N1 mode, `[1:0]` N0 mode: `0=31.25 kHz, 1=15.625 kHz, 2=7.8125 kHz, 3=ch0/ch3 tone clock`).
- `0x18`, `0x19`: Envelope Generator 0 (modulates ch 2) & 1 (modulates ch 5):
  `[7]=EN, [5]=EXT_CLK, [4]=3BIT_RES, [3:1]=SHAPE, [0]=INV_RIGHT`.
- `0x1C`: Global Control (`[1]=FREQ_RESET, [0]=SOUND_EN`).

## 5. Assumption Ledger

| ID | Topic | Assumption / Hardware Decision | Source / Validation |
|---|---|---|---|
| `ASSUMPTION S1` | Sample strobe cadence | Stereo PCM samples are emitted every 144 `osc_ce_i` ticks (7.15909 MHz / 144 = 49,715.90 Hz) so SAA1099 mixes rate-locked with YM3812/YMF262 on Sound Blaster boards. | Rate-aligned with YM3812 (72 ΦM) and YMF262 (288 ΦM). |
| `ASSUMPTION S2` | Noise LFSR polynomial | 18-bit maximal-length LFSR (`bit 0 ^ bit 7` or `bit 17 ^ bit 10`) seeded nonzero on reset/freq-reset, clocked at `f_clk / (256 << mode)` or channel 0/3 rollover. | Philips SAA1099 Data Sheet §Noise Generators. |
| `ASSUMPTION S3` | Analog output stage | External current-to-voltage op-amp and low-pass filter on C/MS / Game Blaster PCBs are outside digital RTL scope; output is signed 16-bit stereo PCM. | Issue `#182` digital boundary. |
