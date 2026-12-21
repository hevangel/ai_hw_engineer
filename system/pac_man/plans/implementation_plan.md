# Pac-Man implementation plan

## Scope

Reconstruct the Namco / Midway Pac-Man (1980) arcade board under
`system/pac_man/`, reusing the repository `zilog_z80` design as the CPU. The
board models memory, memory-mapped I/O, the tilemap/sprite video pipeline, the
Namco WSG sound generator, the watchdog and a browser front panel. No
implementation or verification is claimed until the gates below pass.

## Reused chips

| Chip | Role | Source |
|---|---|---|
| `zilog_z80` | Main CPU, 3.072 MHz, IM 2 interrupts | `design/zilog_z80/src/zilog_z80.sv` |

## Module breakdown

- `src/pac_man.sv` — board top. Instantiates `zilog_z80` plus the memory,
  video, sound and watchdog models; decodes the memory map and memory-mapped
  I/O; runs the run/step/freeze machinery and the host debug windows.
- `src/pac_man_memory.sv` — storage model: ROM, work RAM, videoram, colorram,
  sprite control RAM. Loads the ROM image via `$readmemh` plusarg; storage is an
  explicit external interface blackboxed by synthesis.
- `src/pac_man_video.sv` — tilemap + sprite scanout pipeline producing RGB.
  Reads videoram/colorram/sprite registers through the memory read ports;
  character generator and palette/color-map PROMs loaded at run time.
- `src/pac_man_wsg.sv` — Namco 3-channel 4-bit wavetable sound generator;
  4-bit DAC mixed output, gated by sound enable.
- `src/pac_man_io.sv` — memory-mapped I/O device decode (IN0/IN1/DSW, lamps,
  coin, sound latch, watchdog clear, flip screen, interrupt enable).

## Memory map implementation

`pac_man_memory` and `pac_man_io` mux CPU reads by address:

- 0x0000-0x3FFF ROM (read-only), 0x4000-0x43FF videoram, 0x4400-0x47FF
  colorram, 0x4800-0x4FEF work RAM, 0x4FF0-0x4FFF sprite control RAM.
- 0x5000-0x50FF memory-mapped I/O devices (read or write per device).
- 0x5100-0xFFFF reads return FFh; writes ignored.

CPU writes to ROM are ignored. Writes to videoram/colorram/sprite control RAM
update storage on the registered write edge (one-edge landing, as on the
Space Invaders board).

## Interrupts

The Z80 runs in IM 2. A frame counter advances one count per executed CPU
cycle; at the vblank line the board asserts `int_i` and holds it until the Z80
acknowledges (bus_intack_o). During acknowledge the board drives the fixed
IACK low byte so the handler address is read from `{I, iack_byte}`. The ROM
programs `I` and its vector table.

## Video

224×288 at 60 Hz. For each visible pixel the pipeline:

1. Tile index from videoram at the current tile address.
2. Color attribute from colorram at the same address.
3. 8×8 character pattern from the character generator ROM (2 bits/pixel).
4. Sprite priority: if a sprite covers the pixel, use the sprite tile/color.
5. Combine pixel bits + color → color-map PROM index → palette PROM → RGB.

The host renders the final framebuffer and applies flip screen. Character
generator ROM, color-map PROM and palette PROM are copyrighted; fetched at run
time into `work/`, never committed.

## Sound

Namco WSG: three voices, each with frequency, waveform selector and volume.
Memory writes to 0x5040-0x505F program the voices; 0x5001 bit 0 (sound enable)
gates output. A 4-bit DAC mixes the channels. Follows the documented register
layout; the sequencer ROM interpretation is provisional (spec assumption
ledger).

## Watchdog

A 4-bit counter increments once per vblank. Writes to 0x50C0-0x50FF clear it.
At 16 the counter asserts a board reset that also clears the 0x5000-0x5007
device latches. The frame counter freezes while the host pauses the machine.

## Run/step machinery

Same contract as the Altair / Space Invaders boards: `run_sw` starts the CPU,
`step_sw` single-steps one instruction, `reset_sw` asserts a 3-cycle core
reset, `freeze` stalls the bus (ready=0) so the core parks with all
architectural state preserved. The host polls JSON state (`/api/state`) and
posts controls (`/api/control`).

## Scripts

- `scripts/run_all.sh` — fetch ROMs, lint, board testbench, real-software
  regression, oracle comparison, backend API test, synthesis check.
- `scripts/run_sim.sh` — build and run the persistent simulator with a ROM
  plusarg.
- `scripts/run_lint.sh` — `verilator --lint-only -Wall` on the board RTL plus
  the `zilog_z80` core.
- `scripts/run_synth.sh` — Yosys generic synthesis, storage blackboxed.
- `scripts/fetch_roms.py` — download the Pac-Man ROM set from an immutable
  archive at a pinned revision, verify git-blob SHAs and ROM CRC-32s, build the
  `$readmemh` image.
- `scripts/test_software.py` — real-software regression driving the simulator
  over its JSON command pipe.
- `scripts/test_backend.py` — HTTP API, screen payload, waveform capture.
- `scripts/oracle_board.c` — independent C board model driven by an external
  Z80 emulator; checkpoint and play modes.
- `scripts/build.sh` — build the persistent RTL simulator and the oracle board.

## Plans and reports

- `plans/testplan.md` — this file's sibling; test cases and acceptance gates.
- `report/final_report.md` — recorded results, evidence and known limits after
  verification runs.

## Acceptance gates

1. Lint clean on board RTL + zilog_z80 core.
2. Board testbench boots the original ROM, serves the vblank interrupt, feeds
   the watchdog, and a coin inserts a credit in work RAM.
3. Real-software regression: attract mode, coin + 1P start, score rises, VRAM
   drawn, watchdog never fires.
4. Oracle checkpoint + play agree with the RTL on CPU state and memory image.
5. Backend API and Yosys synthesis pass.
