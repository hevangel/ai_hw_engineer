# Sega SG-1000 specification

## Scope

NTSC SG-1000: CPU, VDP, PSG, work RAM, cartridge slot, joypads, PAUSE.
Not included: SC-3000 keyboard and BASIC cartridge, SK-1100, on-cartridge RAM
or bank mappers, the card catcher, PAL, analog video and audio.

## Sources

- [SG-1000 history](https://en.wikipedia.org/wiki/SG-1000).
- TI TMS9918A data manual and SN76489AN data (see the chip specifications).
- MAME's `sg1000` driver (0.264), used as an external behaviour reference for
  the memory and I/O map and as the test oracle. No firmware is needed: the
  console has no ROM.

## Hardware

| Item | Value |
|---|---|
| Master clock | 10.738635 MHz; CPU and PSG at /3 (3.579545 MHz) |
| Frame | 342×262 pixels at master/2 (59.92 Hz) |
| `0000–BFFF` | cartridge (empty locations read `FF`) |
| `C000–FFFF` | 1 KiB RAM, mirrored |
| I/O `40–7F` | write SN76489AN |
| I/O `80–BF` | VDP data (even) and control (odd) |
| I/O `C0–FF` | joypads: even `DC`, odd `DD`, active low |
| `INT` | VDP interrupt |
| `NMI` | PAUSE switch |

`DC` = {P2 down, P2 up, P1 button 2, button 1, right, left, down, up};
`DD` = {1111, P2 button 2, button 1, right, left}.

Reset is synchronous and held while the cartridge image is written through the
board's load port. Chips: [zilog_z80](../../../design/zilog_z80/),
[ti_tms9918a](../../../design/ti_tms9918a/),
[ti_sn76489](../../../design/ti_sn76489/).

## Assumption ledger

| Row | Assumption | Validation |
|---|---|---|
| `CPU-TIME` | The Z80 is `zilog_z80_timed`: documented T-state totals per instruction, internal states placed after it; no memory wait states modelled | Z80 timing harness; games match MAME within a few frames |
| `PSG-WAIT` | PSG READY drives the Z80 WAIT line, stalling about 32 T after a write | board testbench checks the stall; not checked against a console |
| `OPEN-BUS` | Unmapped I/O reads and interrupt acknowledge return `FF` | software uses IM 1; not validated on hardware |
| `PWR-RAM` | The simulator clears RAM and VRAM at reset | real power-up contents are undefined |

## Host interface

One simulator process, [HOST.md](../../HOST.md) line protocol. Commands:
`STATE`, `FRAMES n` (run unit, `real_rate` 59.92), `PAD a b`, `PAUSE 0|1`,
`RESET`, `CART path`, `SCREEN`, `AUDIO`, `MEM`, `CAPTURE n`, `QUIT`.
Control actions: `RUN`, `STATE`, `FRAMES`, `PAD`, `PAUSE`, `RESET`, `CART`,
`CAPTURE`. Extra routes: `/api/roms`, `/api/audio`, `POST /api/cart`.
Default port 8103. Audio is a half-second buffer of 8-bit samples at 44744 Hz
read through `/api/audio` rather than a Runner drain, so it stays bounded
when no browser is connected.

## Acceptance criteria

The diagnostic cartridge matches MAME exactly (screen, VRAM, RAM), three games
match MAME's screens, and the panel controls work against the RTL.
