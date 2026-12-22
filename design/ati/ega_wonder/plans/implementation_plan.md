# Implementation plan: ATI EGA Wonder

Issue: [#517](https://github.com/hevangel/ai_hw_engineer/issues/517). Status: **not started beyond research**.

## Phase 0: close the specification gaps (blocking)

Done: item 1 in part (800+ disks fetched and traced, spec section 5). Next: dump or locate the video BIOS ROM for the mode-set tables, run the remaining indices (B0, B2, B5, B9, BE) through `ESETUP` and `ETEST` with a card model that answers, and decide whether the target is the 800+ or the 1987 board.

1. Read the 800+ manual and any ATI diskette README/utilities (SMS.COM, LOADGAME.COM, EGATEST) for port-level detail. Record SHA-256 of every input; keep downloads in ignored `work/`.
2. Obtain the video BIOS ROM image (legal source to be documented) and disassemble the ATI-specific initialisation to recover the extended ports.
3. Confirm chip marking and board revision from a photograph or datasheet; update spec section 1.
4. Do not proceed to RTL until each register used by RTL has a cited source or an `ASSUMPTION:` entry (AGENTS.md ledger rule).

## Phase 1: RTL

Reuse, by link and not by copy: the IBM EGA design in [../../ibm_ega](../../ibm_ega/README.md) for the EGA core, and the Graphics Solution CRTC, trace bench and 8086 DOS harness in [../graphics_solution](../graphics_solution/README.md) for CGA/MDA/Hercules. New modules: ATI mode/monitor control, scan converter (double-scan, interlace, shade map), 132-column and 752x410/800x560 timing.

## Phase 2: verification

Independent model derived from the EGA technical reference and the recovered ROM behaviour, not from the RTL. Real-software runs: ATI's own EGATEST, SMS (SuperSwitch) and standard EGA/CGA/Hercules programs on the 8086 harness, with frame comparison. Then lint, formal, mutation and Yosys synthesis as in the Graphics Solution member.

## Phase 3: report and index

Reproducible commands, results and limits in `report/final_report.md`; update `design/README.md` and the ATI family table.
