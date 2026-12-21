# Roland LAPC-I (1989) — ISA MPU-401 & LA Audio Card

The **Roland LAPC-I** (Roland Corporation, 1989) is a full-length 8-bit ISA sound card combining an **MPU-401** MIDI Processing Unit (Intelligent and UART modes) with a **CM-32L / MT-32-compatible Linear Arithmetic (LA)** 32-partial synthesizer and digital reverb engine.

## Why it matters

Before General MIDI, the Roland MT-32 and its ISA card counterpart the LAPC-I set the high-water mark for PC game audio in the late 1980s and early 1990s (Sierra, LucasArts, Origin, Dynamix), driving widespread adoption of MPU-401 Intelligent Mode, Roland SysEx custom patch/LCD programming, and LA wavetable+subtractive synthesis.

## First introduced

**1989** (documented by the 1989 Roland *LAPC-I Owner's Manual*; exact commercial launch month not established here).

Related canonical issue: `hevangel/ai_engineer#183`.

## Architecture

- `src/roland_mpu401.sv` — MPU-401 host controller supporting both **Intelligent Mode** (`0xFF` reset/ACK, `0xAC`/`0xAD` version/revision, `0x0A`/`0x05` play clock, `0x8D`/`0x95` measure/clock-to-host IRQs, `0xD0..0xD7`/`0xDF` track & SysEx sends, `0xE0` tempo, `0xEC` active tracks) and **UART Mode** (`0x3F`).
- `src/roland_la32.sv` — 32-partial time-multiplexed LA synthesizer with MIDI & Roland SysEx (`F0 41 10 16 12 ...`) parser, 20-char LCD message buffer, TVF/TVA envelopes, stereo panning, 4-mode digital reverb, and optional user-supplied external PCM ROM port (no copyrighted Roland ROMs bundled).
- `src/roland_lapc_i.sv` — 8-bit ISA slot card (`330h`/`331h` default, `!AEN`, `RESET DRV`, `IRQ`, ~32 kHz 16-bit stereo PCM).

## Verification

```sh
sh design/roland_lapc_i/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Verification report](report/final_report.md)
