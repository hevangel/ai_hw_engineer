# Verification report: sega_sg_1000

Command: `sh system/sega_sg_1000/scripts/run_all.sh` — passed.

Environment: a cloud container with Verilator 5.020, Yosys 0.33 and MAME
0.264, not the project's Docker image (which pins newer tools and has no
MAME).

| Check | Result |
|---|---|
| Lint | clean with waivers for unconnected debug pins and warnings in the unchanged Z80 core |
| Board testbench | pass |
| Diagnostic cartridge vs MAME | 15 checkpoints over 11 pages: screen, VRAM and RAM identical; tones 440/799 Hz with the same level difference (-5.7 dB) |
| Cheril Perils, Super Uwol, Jet Paco vs MAME | all 15 checkpoint screens pixel-exact against a MAME frame at most 3 frames away; up to 53 VRAM bytes differ |
| Backend API | pass |
| Synthesis | about 20k generic cells with memories blackboxed, no latches |

The games are by the Mojon Twins, CC BY-NC-SA 3.0, fetched at test time and
not committed.

## Found by the MAME comparison and fixed

- Text mode started at x = 8 instead of x = 6.

## Boundaries

- CPU timing is instruction-level (`CPU-TIME`); frame offsets against MAME in
  gameplay follow from this or from the other ledger rows, and were not
  root-caused.
- Speed was about 32 frames per second, roughly half of real time.
- The embedded Surfer viewer was not run.
- No commercial cartridge and no real hardware comparison; NTSC only.
