# Status report: ATI VGA Wonder+ (28800)

`scripts/run_all.sh` passes. Tools are Verilator 5.054 and Yosys 0.72 from PyPI; the project Docker image was not run, and `abc pdr` was replaced by k-induction.

| Step | Result |
| --- | --- |
| Lint | clean apart from unused-signal warnings, which are turned off |
| Formal, register block | k-induction and covers pass |
| Synthesis, memories black-boxed | no latches |
| `check_card.py`: frames, banking, rates, mouse on the RTL | 50/50 |
| `check_dos.py`: ATI DOS utilities on the RTL | 34/34 |

The frame checks cover text (80, 132x25, 132x44), 54h, 55h, 61h, 62h, 63h, 65h, 67h, 6Ah, CGA 640x200, both Hercules pages, and 64h with the XL Plus BIOS.

A pass shows the RTL agrees with the recovered specification and its [assumptions](../spec/spec.md#6-assumption-ledger), not with a real card.

| Issue #758 criterion | State |
| --- | --- |
| Target revision and register specification | Done: 28800-5, secondary sources |
| Specification, plan, assumptions | Done |
| SystemVerilog model, oracle, DOS/Windows checks | RTL done; ATI DOS utilities run; no independent model, no Windows software |
| Verification report and limitations | This file and [spec section 5](../spec/spec.md#5-gaps) |
