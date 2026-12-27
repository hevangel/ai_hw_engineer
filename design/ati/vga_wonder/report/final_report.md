# Status report: ATI VGA Wonder

First RTL stage (spec 5.1). `scripts/run_all.sh`: lint, formal prove and 3 covers, synthesis (28557 cells, memories black-boxed), 27/27 ROM mode checks, 9/9 frame checks on the RTL. Tools are Verilator 5.054 and Yosys 0.72 from PyPI; the project Docker image was not run, and `abc pdr` was replaced by k-induction.

`scripts/check_modes.py` runs BIOS V3-1.02 on an 8086 emulator against a register-shadow stub: **27 of 27 checks pass**. A pass shows the ROM's programming agrees with the manual under the stub's assumptions A1-A3, and the 400-line setting depends on an EEPROM value found by sweep; it does not verify any hardware.

| Issue #518 criterion | State |
| --- | --- |
| Revision and register specification | Draft: 18800, registers from ROM writes and secondary sources |
| Specification, plan, assumptions | Draft |
| SystemVerilog model, oracle, DOS/Windows checks | Partial: first RTL stage; no DOS software or independent card model |
| Verification report and limitations | Partial (this file) |
