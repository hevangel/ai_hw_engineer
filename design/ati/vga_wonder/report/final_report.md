# Status report: ATI VGA Wonder (18800)

`scripts/run_all.sh` passes. Tools are Verilator 5.054 and Yosys 0.72 from PyPI; the project Docker image was not run, and `abc pdr` was replaced by k-induction.

| Step | Result |
| --- | --- |
| Lint | clean apart from unused-signal warnings, which are turned off for the card |
| Formal, register block | k-induction and 3 covers pass |
| Synthesis, memories black-boxed | 31122 cells, no latches |
| ROM mode sets against manual App. B (register stub) | 27/27 |
| Pixel-compared frames, ROM running on the RTL | 31/31 |
| Horizontal and vertical rates | 9/9 |
| Bus mouse registers | 9/9 |
| ATI DOS utilities on the RTL (`check_dos.py`) | 34/34 |
| IBM VGA core with `ATI_VGA_EXT`: 29 directed tests, 8 random seeds, clock-ratio test | pass; BIOS stages and coverage gate skipped |

The frame checks cover text, 640x480x16, 132x44, modes 54h, 61h, 62h, 63h, 65h, 67h, CGA 640x200 and 320x200, and both Hercules pages. In an earlier stage, forcing B7h bit 3 to 1 failed 2 frame checks; the later scan logic has not been mutation tested.

Passing shows that the RTL agrees with the recovered specification and its [assumptions](../spec/spec.md#7-assumption-ledger). It does not show that a real card behaves this way.

| Issue #518 criterion | State |
| --- | --- |
| Revision and register specification | Done for the 18800, from the ROM, manual and secondary sources |
| Specification, plan, assumptions | Done |
| SystemVerilog model, oracle, DOS/Windows checks | RTL done; the oracle is rebuilt images and the BIOS; ATI DOS utilities run; no independent card model and no Windows software |
| Verification report and limitations | This file and [spec section 6](../spec/spec.md#6-gaps) |
