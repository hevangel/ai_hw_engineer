# Motorola MC68020

The MC68020 (1984) is Motorola's first full 32-bit 68k microprocessor:
a 32-bit address bus (4 GiB), Master/Interrupt/User stack pointer banking
(`MSP`/`ISP`/`USP`), cache control registers (`CACR`/`CAAR`), scaled
brief-extension indexing (`*1`/`*2`/`*4`/`*8`), 32-bit branch
displacements (`Bcc.L`/`BRA.L`/`BSR.L`), `EXTB.L`, `LINK.L`, and 32-bit
multiply/divide (`MULU.L`/`MULS.L`/`DIVU.L`/`DIVS.L`, including 64-bit
products and dividends).

Motorola announced the MC68020 in **1984** (see the
[MC68020 history](https://en.wikipedia.org/wiki/Motorola_68020)). The
core extends this repository's MC68010 implementation
(`design/motorola_68010/src/motorola_68010.sv`, PR #732).

## This design

- [spec/spec.md](spec/spec.md) — MC68020 architectural contract and assumption ledger.
- [plans/implementation_plan.md](plans/implementation_plan.md) — implementation steps.
- [plans/testplan.md](plans/testplan.md) — directed self-checking verification plan.
- [src/motorola_68020.sv](src/motorola_68020.sv) — MC68020 RTL core.
- [tb/tb_m68020.cpp](tb/tb_m68020.cpp) — Verilator C++ testbench (12 / 12 PASS).
- [scripts/run_all.sh](scripts/run_all.sh) — lint + simulation runner.
- [report/final_report.md](report/final_report.md) — verification results and limits.

## Verification status

- **Directed Verilator suite** (`tb/tb_m68020.cpp`): **12 / 12 PASS**.
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**.
- **Yosys 0.33** (`read_verilog -sv; hierarchy -check; check`): **PASS**.
- **Open**: full-format/memory-indirect extension words, `BF*`, `CALLM`/`RTM`, `CAS`/`CAS2`, `CHK2`/`CMP2`, coprocessor ops, formal properties, Yosys `synth` refactor, and real historical software regression.
