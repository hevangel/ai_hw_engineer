# Creative Sound Blaster Family (1.0+C/MS, 2.0, Pro 2, 16) Specification

Related canonical issues: `hevangel/ai_engineer#125` (DSP & Mixer family), `hevangel/ai_engineer#138` (Sound Blaster ISA cards).

## 1. Overview

The **Creative Sound Blaster** family (1989–1992) defined IBM PC digital audio by combining Yamaha OPL FM synthesis with a Creative DSP for DMA/direct PCM playback, hardware mixers (CT1345 / CT1745), and (on SB 1.0) dual Philips SAA1099 C/MS sockets.

This design provides reusable, synthesizable SystemVerilog modules for the complete family:
- `src/sb_dsp.sv` — Creative Sound Blaster DSP (parameterized for DSP v1.05 / v2.01 / v3.02 / v4.05): reset (`0xAA`), direct DAC (`0x10`), single-cycle & auto-init 8-bit DMA (`0x14`, `0x1C`, `0x90`, `0x91`, `0xC0..0xCF`), SB16 16-bit DMA (`0xB0..0xBF`), time constant (`0x40`), SB16 sample rate (`0x41`), block size (`0x48`), speaker control (`0xD1`/`0xD3`/`0xD8`), halt/continue (`0xD0`/`0xD4`/`0xD5`/`0xD6`/`0xD9`/`0xDA`), ID (`0xE0`), version (`0xE1`), test reg (`0xE4`/`0xE8`), and IRQ trigger (`0xF2`/`0xF3`).
- `src/sb_mixer.sv` — Creative CT1345 (SB Pro 2) & CT1745 (SB 16) stereo mixer with volume scaling, stereo switch, and SB16 IRQ/DMA/Interrupt-Status registers (`0x80`/`0x81`/`0x82`).
- `src/sound_blaster.sv` — Complete ISA card integrating `sb_dsp`, `sb_mixer`, [`yamaha_ym3812`](../yamaha_ym3812/README.md) (SB 1.0/2.0), [`yamaha_ymf262`](../yamaha_ymf262/README.md) (SB Pro 2/16), and dual [`philips_saa1099`](../philips_saa1099/README.md) (SB 1.0+C/MS) via `parameter CARD_MODE` (`0`=SB1.0+CMS, `1`=SB2.0, `2`=SB Pro 2, `3`=SB16).

## 2. ISA I/O Map (Default `BASE_ADDR = 10'h220`, plus AdLib Mirror `388h`–`38Bh`)

| Offset | SB 1.0+C/MS | SB 2.0 | SB Pro 2 | SB 16 |
|---|---|---|---|---|
| `+00h/+01h` | SAA1099 #0 | — | OPL3 Bank 0 | OPL3 Bank 0 |
| `+02h/+03h` | SAA1099 #1 | — | OPL3 Bank 1 | OPL3 Bank 1 |
| `+04h/+05h` | — | — | CT1345 Mixer | CT1745 Mixer |
| `+06h` | DSP Reset | DSP Reset | DSP Reset | DSP Reset |
| `+08h/+09h` | YM3812 OPL2 | YM3812 OPL2 | OPL3 Bank 0 | OPL3 Bank 0 |
| `+0Ah` | DSP Read Data | DSP Read Data | DSP Read Data | DSP Read Data |
| `+0Ch` | DSP Write Cmd/Data & Status | DSP Write Cmd/Data & Status | DSP Write Cmd/Data & Status | DSP Write Cmd/Data & Status |
| `+0Eh` | DSP Read Status / 8-bit IRQ Ack | DSP Read Status / 8-bit IRQ Ack | DSP Read Status / 8-bit IRQ Ack | DSP Read Status / 8-bit IRQ Ack |
| `+0Fh` | — | — | — | 16-bit IRQ Ack |
| `388h/389h` | YM3812 Mirror | YM3812 Mirror | OPL3 Bank 0 Mirror | OPL3 Bank 0 Mirror |
| `38Ah/38Bh` | — | — | OPL3 Bank 1 Mirror | OPL3 Bank 1 Mirror |

## 3. Assumption Ledger

| ID | Topic | Assumption / Hardware Decision | Source / Validation |
|---|---|---|---|
| `ASSUMPTION B1` | DSP MCU abstraction | Physical Sound Blaster cards used a masked Intel 8051-family MCU running proprietary Creative firmware. `sb_dsp.sv` implements the documented register-level DSP protocol and DMA/IRQ state machine cleanly in RTL without requiring copyrighted Creative ROM binaries. | Creative *Sound Blaster Series Hardware Programming Guide* (1993). |
| `ASSUMPTION B2` | Sample-rate clock divider | `osc_ce_i` is 14.31818 MHz; DSP sample ticks divide `osc_ce_i` using the programmed time constant (`0x40`) or explicit SB16 Hz rate (`0x41`). | Matches ISA `OSC` used by `adlib_msc` and `yamaha_ymf262`. |
| `ASSUMPTION B3` | DMA handshake | 8-bit DMA (`dreq8_o`/`dack8_n_i`) and 16-bit DMA (`dreq16_o`/`dack16_n_i`) transfer PCM samples directly from the ISA bus data lines (`d_i` / `d16_i`) per sample period, compatible with `intel_8237`. | IBM PC/AT ISA DMA protocol. |
