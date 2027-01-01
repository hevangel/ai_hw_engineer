# Intel Pentium II

Intel's [April 1997 datasheet](https://datasheets.chipdb.org/Intel/x86/Pentium%20II/24333501.PDF)
describes the first 233, 266 and 300 MHz desktop parts. Introduced in
1997, the Pentium II combined the out-of-order P6 core with MMX and
moved the L2 to a dedicated half-speed bus inside a Slot 1 cartridge.
The datasheet date identifies the document revision. We leave the exact
launch day unspecified.

[Member #423](https://github.com/hevangel/ai_hw_engineer/issues/423)
targets SL264, stepping C0. The [standalone MMX unit](src/p2_mmx_exec.sv)
decodes opcode and ModR/M fields, executes packed operations and moves,
and supplies retirement writes for the shared physical x87 state.
It cannot yet fetch or execute a program. The Pentium Pro
core remains unchanged.

Run `bash scripts/run_all.sh` on x86-64 Linux with MMX, GCC, Verilator
and Yosys with slang. Set `YOSYS=yowasp-yosys` for YoWASP.

- [Member specification and Intel sources](spec/spec.md)
- [Implementation sequence](plans/implementation_plan.md)
- [Native test plan](plans/testplan.md) and [formal scope](plans/formal_plan.md)
- [Measurements and limitations](report/final_report.md)
