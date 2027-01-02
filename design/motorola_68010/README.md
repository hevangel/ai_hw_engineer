# Motorola MC68010

The MC68010 (1982) is the direct successor to the MC68000 and the first
virtual-memory-capable processor in the 68k family. It retains the
MC68000 user ISA while adding the Vector Base Register (`VBR`), alternate
address-space function-code registers (`SFC`/`DFC`), privileged
`MOVEC`/`MOVES`, `RTD #d16`, unprivileged `MOVE from CCR`, privileged
`MOVE from SR` (enabling full hardware virtualization), `BKPT #0..7`
(trapping as Illegal Instruction), and Format `$0` exception stack frames
with `RTE` format checking (Format Error vector 14).

Motorola announced the MC68010 in **1982** (no exact day is asserted
here; see the [MC68010 history](https://en.wikipedia.org/wiki/Motorola_68010)).
The core extends this repository's verified MC68000 implementation
(`design/motorola_68000/src/motorola_68000.sv`).

## This design

- [spec/spec.md](spec/spec.md) — MC68010 architectural contract and assumption ledger.
- [plans/implementation_plan.md](plans/implementation_plan.md) — implementation steps.
- [plans/testplan.md](plans/testplan.md) — directed self-checking verification plan.
- [src/motorola_68010.sv](src/motorola_68010.sv) — MC68010 RTL core.
- [tb/tb_m68010.cpp](tb/tb_m68010.cpp) — Verilator C++ testbench (14 / 14 PASS).
- [scripts/run_all.sh](scripts/run_all.sh) — lint + simulation runner.
- [report/final_report.md](report/final_report.md) — verification results and limits.

## Verification status

- **Directed Verilator suite** (`tb/tb_m68010.cpp`): **14 / 14 PASS**.
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**.
- **Yosys 0.33** (`read_verilog -sv; hierarchy -check; check`): **PASS** (full `proc`/`synth` remains open pending combinational submodule split).
- **Open**: Formal properties (`formal/`), full Format `$8` Group 0 bus/address error continuation frames, and real historical software regression.
