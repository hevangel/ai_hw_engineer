# Final design report: Pac-Man system

## 1. Executive summary

The Pac-Man (Namco/Midway, 1980) arcade board reconstruction under
`system/pac_man/` is scaffolded and specified, but **no implementation or
verification is claimed yet** (issue #575, status Planned). The board RTL,
testbench, verification scripts, independent oracle model, host web cabinet
and documentation are written; the real-software regression cannot run until
the copyrighted Namco ROM set is pinned in `scripts/fetch_roms.py` and the
system is brought up in the project's tool image.

## 2. Design overview

- Module: `pac_man` board top instantiating `zilog_z80` (3.072 MHz, IM 2)
  plus `pac_man_memory`, `pac_man_io`, `pac_man_video`, `pac_man_wsg`.
- Target machine: Namco/Midway Pac-Man (1980).
- Scope: 16 KiB ROM, ~2 KiB RAM, 1 KiB videoram + 1 KiB colorram, 8 sprites,
  memory-mapped I/O at 0x5000-0x50FF, Namco WSG sound, vblank watchdog,
  browser front panel.
- Out of scope: pin timing, bus contention, copyrighted PROMs/character ROM
  (fetched at run time), sound sequencer ROM interpretation, cocktail flip,
  coin payout, later Namco revisions.

## 3. Verification status

| Gate | Status | Reason |
|---|---|---|
| Lint (board + zilog_z80) | Not run | needs tool image |
| Board testbench | Not run | needs ROM + tool image |
| Real-software regression | Not run | ROM hashes TBD in fetch_roms.py |
| Oracle comparison | Not run | ROM + credit/score addresses TBD |
| Backend API | Not run | needs tool image |
| Yosys synthesis | Not run | needs tool image |

ROM fetch hashes, credit/score work-RAM addresses, and the IM 2 IACK byte are
recorded as assumptions/TODOs in `spec/spec.md`, `scripts/fetch_roms.py`,
`scripts/test_software.py` and `scripts/oracle_board.c`.

## 4. Known issues and limitations

- `scripts/fetch_roms.py` stages an all-FF placeholder until the Pac-Man ROM
  archive is pinned; the board is structurally simulatable but does not boot
  the real game.
- Credit/score addresses in `test_software.py` and `oracle_board.c` are
  placeholders (0x4800/0x4801) pending a disassembly.
- IM 2 IACK byte is modeled as a fixed 0x00; the ROM's vector table must be
  at {I, 0x00}.
- Namco WSG register interpretation is a functional approximation (the
  sequencer ROM is not reproduced).

## 5. Sign-off

No gates have passed yet; this report is replaced as verification lands.
