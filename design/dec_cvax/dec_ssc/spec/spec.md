# DEC SSC (`DC511` / `DC551`) Specification

## Overview

- **Part ID:** `DC511` (`78322-GA`, `21-24942-03`) / `DC551` (`78332-GA`, `21-24942-01`).
- **Packages:** `dec_ssc_pkg` (`src/dec_ssc_pkg.sv`), top module `dec_ssc` (`src/dec_ssc.sv`).
- **Independent oracle:** Host SIMH `/usr/bin/vax` V3.8-1 (KA655) probed directly on `20140000..201407FF`.

## Register Map (Offset from `SSCBR`, Default `30'h2014_0000`)

| Offset | Name | Reset | Mask / Semantics (SIMH KA655 Verified) |
|---:|---|---:|---|
| `+0x000` | `SSCBR` | `32'h2014_0000` | RW mask `32'h3FFF_FC00` (relocates 2 KB window) |
| `+0x010` | `SSCCR` | `32'h8000_0000` | Bit 31 (`BTL` battery-low) W1C; RW mask `32'h0BF7_F777` |
| `+0x020` | `CDAL_BTO` | `32'h0000_0000` | RW mask `32'h00FF_FFFF`; bits 31 (`BTO`) & 30 (`RWT`) W1C |
| `+0x030` | `LED` | `32'h0000_0000` | RW mask `32'h0000_000F`, drives `led_out[3:0]` |
| `+0x100` | `TCR0` | `32'h0000_0000` | RW `0x0000_0045` (`IE=6, STP=2, RUN=0`); W1P `SGL=5, XFR=4`; W1C `ERR=31, INT=7` |
| `+0x104` | `TIR0` | `32'h0000_0000` | 32-bit timer 0 interval counter (RW) |
| `+0x108` | `TNIR0` | `32'h0000_0000` | 32-bit timer 0 next-interval reload value (RW) |
| `+0x10C` | `TIVR0` | `32'h0000_0000` | RW mask `32'h0000_03FC`, drives `t0_vec[9:0]` |
| `+0x110..0x11C` | `TCR1/TIR1/TNIR1/TIVR1` | `0` | Same semantics as Timer 0, drives `irq_t1` & `t1_vec[9:0]` |
| `+0x130` | `AD0MAT` | `32'h0000_0000` | RW mask `32'h3FFF_FFFC` |
| `+0x134` | `AD0MSK` | `32'h0000_0000` | RW mask `32'h3FFF_FFFC` |
| `+0x140` | `AD1MAT` | `32'h0000_0000` | RW mask `32'h3FFF_FFFC` |
| `+0x144` | `AD1MSK` | `32'h0000_0000` | RW mask `32'h3FFF_FFFC` |
| `+0x400..0x7FF` | `NVRAM` | `0` | `NVRAM_WORDS` (default 256) × 32-bit byte-enabled SRAM |

## Timer Semantics

- `XFR` (write bit 4 = 1): `TIR <= TNIR`.
- `SGL` (write bit 5 = 1) or `(RUN && timer_tick)`: increments `TIR` by 1.
- On overflow (`32'hFFFF_FFFF -> 32'h0000_0000`):
  - If `INT` was already 1, set `ERR <= 1'b1`.
  - Set `INT <= 1'b1`.
  - Reload `TIR <= TNIR` unconditionally on overflow, and clear `RUN <= 1'b0` when `STP=1` (verified directly on host SIMH `/usr/bin/vax` V3.8-1 KA655: `TNIR0=0xFFFFFFFF`, `XFR+STP`, `SGL+STP` -> `TIR0=0xFFFFFFFF`, `TCR0=0x00000084`).
- `irq_t0 = tcr0_ie && tcr0_int`, `irq_t1 = tcr1_ie && tcr1_int`.

## Address-Match Comparators

- `ad0_match = mon_valid && (((mon_addr_aligned ^ ad0mat) & ~ad0msk) == 32'd0)`
- `ad1_match = mon_valid && (((mon_addr_aligned ^ ad1mat) & ~ad1msk) == 32'd0)`

## Console UART & `TODR` Sideband

- `cons_sel`: `0=TODR`, `1=RXCS`, `2=RXDB`, `3=TXCS`, `4=TXDB`.
- `TXCS` resets to `32'h0000_0080` (`RDY=1`), matching SIMH `MFPR #34`. `RXCS` resets to `32'h0000_0000`, matching SIMH `MFPR #32`.
- `TODR` increments on `timer_tick` (and is writable via `cons_wr`).

## Assumptions & Limitations

- `ASSUMPTION:` NVRAM resets to `0` on synchronous `rst_n` to match SIMH's unattached battery-backed NVR state; real hardware retains NVRAM across power cycles using an external lithium battery.
- `ASSUMPTION:` Serial UART is abstracted to a synchronous byte-stream valid/ready handshake rather than asynchronous RS-232 baud-rate framing.
- `DC511` vs `DC551` analog/electrical timing differences and boot-ROM chip-select wait-state profiles are outside this model's scope.
