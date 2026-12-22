# Pac-Man test plan

## Gate 1 — Lint

`verilator --lint-only -Wall --top-module pac_man` on `pac_man.sv`,
`pac_man_memory.sv`, `pac_man_video.sv`, `pac_man_wsg.sv`, `pac_man_io.sv`
plus `design/zilog_z80/src/zilog_z80.sv` and `design/zilog_z80/src/zilog_z80_alu.sv`.
No errors; warnings reviewed and justified.

## Gate 2 — Board testbench (`tb/tb_top.sv`)

Boots the original ROM through reset and runs to the attract loop:

- Both ROM halves reachable; the boot code at 0003h executes (JMP to the start
  routine) — ROM present, not all-FF.
- The vblank interrupt fires once per frame and its handler is entered (PC
  reaches the ISR vector from `{I, iack_byte}`).
- Interrupt cadence near steady state: `interrupt_count >= 2 * frame_count - 20`
  (two events per frame, masked while DI).
- A coin (IN0 bit 5 pulsed 0→1) increments the BCD credit counter in work RAM.
- The watchdog never fires during boot/attract/coin handling.
- No CPU fault and no halt during the run.
- Frame count and instruction count advance (machine is executing).
- Sprite and tile control writes land in sprite RAM / colorram (peeked back).

## Gate 3 — Real-software regression (`test_software.py`)

Drives the persistent simulator over its JSON pipe against the original ROM:

1. Attract mode: run with interrupts; VRAM/colorram become non-zero; the
   attract score header decodes through the ROM's own character generator and
   color map (pixel-level gate, not just byte equality).
2. Coin + one-player start: credit appears, then a game begins (PC leaves the
   attract loop).
3. Play: sweep right while pulsing fire; the score (BCD in work RAM) rises.
4. Watchdog: `watchdogResets == 0` throughout.
5. The independent oracle (`oracle_board.c` driven by an external Z80 emulator)
   plays the same script and also scores, proving an independent model agrees
   on playable behavior.

## Gate 4 — Oracle comparison (`oracle_board.c`)

Checkpoint mode: stop at an instruction boundary with interrupts never taken;
compare CPU state (PC, SP, A, F, B, C, D, E, H, L) and the full decoded 0x0000-
0x4FFF memory image byte-for-byte between RTL and the oracle twin.

## Gate 5 — Backend API (`test_backend.py`)

Health, state polling, run/stop toggle, input-port writes validated (0-255) and
rejected outside range, invalid actions rejected with 400, waveform capture
returns an FST with `captureVersion`, `Content-Length` matches and the
`X-Waveform-Version` header is present.

## Gate 6 — Synthesis (`run_synth.sh`)

Yosys generic synthesis of `pac_man` + `zilog_z80` with the storage model
blackboxed; `check -assert` clean; `stat` reported.

## Known exclusions

Cycle-accurate T-state timing, the copyrighted character generator / palette /
color-map PROM contents (fetched at run time), and the exact Namco sound
sequencer ROM interpretation are outside these gates; each is listed in the
spec assumption ledger with its validation status.
