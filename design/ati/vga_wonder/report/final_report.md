# Status report: ATI VGA Wonder

Research checkpoint. No RTL, simulation, formal or synthesis has been run.

`scripts/check_modes.py` runs BIOS V3-1.02 on an 8086 emulator against a register-shadow stub: **26 of 26 checks pass**. A pass shows the ROM's programming agrees with the manual under the stub's assumptions A1-A3, and the 400-line setting depends on an EEPROM value found by sweep; it does not verify any hardware.

| Issue #518 criterion | State |
| --- | --- |
| Revision and register specification | Draft: 18800, registers from ROM writes and secondary sources |
| Specification, plan, assumptions | Draft |
| SystemVerilog model, oracle, DOS/Windows checks | Not started |
| Verification report and limitations | Not started (this is a research status) |
