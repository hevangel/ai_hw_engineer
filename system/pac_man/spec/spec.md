# Pac-Man (Namco/Midway, 1980) virtual-platform specification

## Machine and sources

Reconstruct the Namco / Midway **Pac-Man** (1980) arcade board: the repository's
verified Zilog Z80 at 3.072 MHz, 16 KiB game ROM, ~2 KiB work RAM, 2 KiB video
RAM (tile information + per-tile color), 8 hardware sprites, memory-mapped I/O
at 0x5000-0x50FF (controls, DIP switches, start lamps, coin lockout/counter,
sound enable), the Namco 3-channel 4-bit wavetable sound generator (WSG), and
the vblank watchdog. The original Namco ROM set runs unmodified in RTL; there is
no loader, no BIOS and no host interception.

First introduced: **1980** (Namco, Japan; Midway licensed US release the same
year). Only the year-level claim is made here.

Primary sources:

- [Chris Lomont, Pac-Man Emulation Guide v0.1, October 2008](https://www.lomont.org/software/games/pacman/PacmanEmulation.pdf):
  memory map, memory-mapped I/O devices, watchdog, video geometry, color PROM,
  input ports and sound registers. Consulted as the hardware authority.
- [MAME `pacman` driver](https://github.com/mamedev/mame/blob/master/src/mame/pacman/pacman.cpp):
  memory map, input port bit definitions, DIP switch definitions, sound register
  layout. Code-level ground truth: the addresses the game actually reads/writes.
- [Obscure Wiki — Namco Pac-Man Memory Mapped I/O](https://obscure.nesdev.org/wiki/Namco_Pac-Man/Memory_Mapped_I_O):
  IN0/IN1/DSW bit definitions, sound register interpretation, watchdog reset.
- Original ROM: Namco, © 1980 Namco/Midway — copyrighted, never committed.
  `scripts/fetch_roms.py` downloads the four 4 KiB images from an immutable
  archive at a pinned git revision into the ignored `work/` folder, verifies the
  container git-blob hashes and the ROM CRC-32 values against the canonical
  MAME `pacman` driver checksums — an independent cross-check of the archive's
  authenticity.
- CPU clock 3.072 MHz (12.288 MHz crystal ÷ 4) and 60 Hz refresh per the
  hardware pages and MAME driver.

## Hardware boundary

`pac_man` (`src/pac_man.sv`) instantiates the repository `zilog_z80` and models
the board. One rising clock edge is one implementation step; every bus transfer
completes in one step (`bus_ready_i` tied high), the functional bus contract of
the Z80 design. The nominal 3.072 MHz rate appears only in interrupt/frame
bookkeeping, not in per-cycle pin timing.

The Z80 runs in **interrupt mode 2 (IM 2)**. The vblank interrupt asserts
`int_i`; during interrupt acknowledge the board supplies the low vector byte so
the handler address is read from `{I, iack_byte}`. The ROM programs the `I`
register and its vector table; the IACK byte is a fixed value supplied by the
board (see assumption ledger).

### Memory map

| Range | Contents |
|---|---|
| 0000h–0FFFh | ROM: pacman.6e (read-only; CPU writes ignored) |
| 1000h–1FFFh | ROM: pacman.6f |
| 2000h–2FFFh | ROM: pacman.6h |
| 3000h–3FFFh | ROM: pacman.6j |
| 4000h–43FFh | Video RAM: tile information, 1 KiB = 32×32 tiles of 8×8 px |
| 4400h–47FFh | Video RAM: per-tile color / palette attributes, 1 KiB |
| 4800h–4FEFh | Work RAM, ~2 KiB |
| 4FF0h–4FFFh | Sprite control: 8 pairs (sprite number+flips, palette), write-only |
| 5000h–50FFh | Memory-mapped I/O devices (see below) |
| 5100h–FFFFh | not decoded; reads return FFh |

ROM contents load from a `$readmemh` image supplied by plusarg (built in
`work/` from the fetched binaries); the copyrighted bytes never enter Git.
Power-up RAM/VRAM is zero. Reads at 5100h+ return FFh.

### Memory-mapped I/O (0x5000–0x50FF)

All devices below are accessed as ordinary memory locations by the Z80; a read
or write to the address touches the device. Byte granularity: each listed byte
is its own device register; adjacent bytes in a 64-byte region alias the same
register (the hardware decodes only a few address lines).

| Address | Read | Write |
|---|---|---|
| 5000h | IN0 (joystick, coin, credit) | Interrupt enable (bit 0: 0=off, 1=on) |
| 5001h | — | Sound enable (bit 0: 0=off, 1=on) |
| 5002h | — | Aux board enable |
| 5003h | — | Flip screen (bit 0: 0=normal, 1=flipped) |
| 5004h | — | 1P start lamp |
| 5005h | — | 2P start lamp |
| 5006h | — | Coin lockout |
| 5007h | — | Coin counter (trigger on 0→1) |
| 5040h–504Fh | IN1 (2P joystick, start buttons) | Sound voice 1 (5045h = waveform selector) |
| 5050h–505Fh | — | Sound voices 1–3 frequency / volume |
| 5060h–506Fh | — | Sprite x/y coordinates (8 sprites × 2 bytes) |
| 5080h–50BFh | DIP switch settings | — |
| 50C0h–50FFh | — | Watchdog reset |

### IN0 (read at 0x5000)

Bit meanings (single-player upright), active-low inputs:

| Bit | Source |
|---|---|
| 0 | Joystick up |
| 1 | Joystick left |
| 2 | Joystick right |
| 3 | Joystick down |
| 4 | Rack test switch |
| 5 | Coin slot 1 (0→1 edge) |
| 6 | Coin slot 2 (0→1 edge) |
| 7 | Credit button |

### IN1 (read at 0x5040, cocktail/2P)

| Bit | Source |
|---|---|
| 0 | 2P joystick up |
| 1 | 2P joystick left |
| 2 | 2P joystick right |
| 3 | 2P joystick down |
| 4 | Board test switch |
| 5 | 1P start button |
| 6 | 2P start button |
| 7 | Cabinet mode (0=table, 1=upright) |

### DIP switches (read at 0x5080)

Difficulty, bonus-pac points, number of lives, coinage / play mode per the MAME
driver input ports; individual bits documented in `plans/implementation_plan.md`.

### Video

224×288 pixels, 28×36 tiles of 8×8 px, 60 Hz. Tile `n` at videoram byte `n`
(0x4000–0x43FF) with color/attribute from colorram (0x4400–0x47FF). Character
definitions live in a 4 KiB character generator ROM (256 8×8 characters, 2 bits
per pixel = 16 bytes each); the displayed color combines 6 bits from colorram
with the 2 bits defining each pixel through a 256-entry 4-bit color-map PROM,
then through a 32-entry 8-bit palette PROM (3-bit R, 3-bit G, 2-bit B; only the
lower 16 entries hold color, the upper 16 are black). 8 hardware sprites are
drawn on top of the tilemap; sprite y/x at 0x5060–0x506F, sprite control
(number+flips) at 0x4FF0h–0x4FFFh and sprite palette at 0x4FF1h–0x4FFFh.

Flip screen (port 5003h bit 0) mirrors the playfield for cocktail cabinets;
this reconstruction is the upright cabinet by default with flip supported.

CRT phosphor, scanout timing and video/CPU bus arbitration are outside the
model: the CPU reads and writes video RAM as ordinary memory, as the real board
allows.

### Sound

Namco 3-channel 4-bit wavetable sound generator (WSG). Three voices, each
programmable for frequency, waveform selector and volume; a 4-bit DAC mixes the
channels to the speaker. Sound enable at 0x5001h bit 0 gates all output. The
exact sequencer ROM interpretation of the sound register nybbles is not fully
published; the implementation follows the documented register layout (see
assumption ledger).

### Interrupts

The vblank interrupt fires once per 60 Hz frame. The Z80 is in IM 2: the board
asserts `int_i` and supplies the low IACK byte during interrupt acknowledge, so
the handler address is fetched from `{I, iack_byte}`. The ROM sets `I` and its
vector table. The first interrupt after reset follows the beam-reset phase, not
cycle-documented; modeled as vblank-aligned.

### Watchdog

A 4-bit counter increments once per vblank. Writes to 0x50C0–0x50FF clear it.
At 16 the counter resets the CPU and the 0x5000–0x5007 device latches. The code
kicks the dog roughly three times per frame; the window must exceed the longest
un-fed stretch in the attract loop.

## Verification and scope

`scripts/run_all.sh` must pass:

1. Strict lint of the board RTL (verilator --lint-only -Wall).
2. Board testbench: boot the original ROM through reset into the attract loop;
   verify the vblank interrupt reaches its handler; verify an input bit reaches
   the credit logic (coin inserts a credit in work RAM); verify the watchdog is
   fed throughout; verify sprite and tile register writes land.
3. Real-software regression (`scripts/test_software.py`): the original ROM boots
   to attract mode; VRAM/colorram are drawn; a coin + 1P start begins a game;
   the score (BCD in work RAM) rises while firing; the watchdog never fires.
4. Independent-oracle comparison (`scripts/oracle_board.c`): a C model of this
   board driven by an external Z80 emulator runs the same ROM; the regression
   compares decoded memory image plus CPU state at checkpoints. The oracle is
   never derived from this RTL.
5. Backend HTTP API test and a Yosys synthesis check (storage blackboxed).

Out of scope: original T-state/pin timing, video/CPU bus contention, the
character generator and palette/color-map PROM contents (copyrighted, fetched at
run time), the exact Namco sound sequencer ROM interpretation, cocktail-cabinet
screen flip beyond the latch, coin payout hardware, and later Namco board
revisions.

| Assumption or evidence gap | Independent evidence | Status |
|---|---|---|
| Memory-mapped I/O at 0x5000-0x50FF (not Z80 IN/OUT) | MAME driver address map; Lomont guide "all hardware is memory-mapped" | Validated against MAME |
| Z80 interrupt mode 2; board supplies fixed IACK byte | Lomont guide states IM 2; actual IACK byte not cycle-documented | Model choice; documented |
| Vector table / I register values set by the ROM | ROM behavior; not independently pinned | To be validated by boot |
| DIP switch bit fields | MAME driver input ports | Model choice; documented |
| Sound register → waveform/frequency/volume mapping | MAME driver + Obscure Wiki register layout | Provisional; sequencer ROM not reproduced |
| 32-entry palette PROM, lower 16 entries color | Lomont guide; 82s123.7f | Documented; PROM not committed |
| Character generator ROM (256×8×8, 2bpp) | Lomont guide | Not committed; fetched at run time |
| Watchdog window = 16 vblanks (~267 ms at 60 Hz) | 74LS161 4-bit counter, one increment per vblank | Documented; tuned after long-run attract |
| Sprite control register layout (number+flips, palette, x/y) | Lomont guide + MAME spriteram | Documented; sprite rendering validated visually |
| RAM at 0x4800-0x4FEF mirrors/aliases undecoded | Lomont memory map | Implemented; game does not depend on holes |
