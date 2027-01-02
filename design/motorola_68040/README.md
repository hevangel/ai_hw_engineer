# Motorola MC68040

The MC68040 (1990) is Motorola's fourth-generation 32-bit 68k
microprocessor, featuring a pipelined integer core, dual 4 KB instruction
and data caches, separate instruction and data MMUs, the 16-byte burst
`MOVE16` block-transfer instruction, and cache/ATC management instructions
(`CINVL`/`CINVP`/`CINVA`, `CPUSHL`/`CPUSHP`/`CPUSHA`, `PFLUSH*`).

Motorola introduced the MC68040 in **1990** (see the
[MC68040 history](https://en.wikipedia.org/wiki/Motorola_68040)). This
core extends this repository's merged MC68030 implementation
(`design/motorola_68030/src/motorola_68030.sv`, PR #744).

## This design

- [spec/spec.md](spec/spec.md) — MC68040 architectural contract and assumption ledger.
- [plans/implementation_plan.md](plans/implementation_plan.md) — implementation steps.
- [plans/testplan.md](plans/testplan.md) — directed self-checking verification plan.
- [src/motorola_68040.sv](src/motorola_68040.sv) — MC68040 RTL core.
- [tb/tb_m68040.cpp](tb/tb_m68040.cpp) — Verilator C++ testbench (10 / 10 PASS).
- [scripts/run_all.sh](scripts/run_all.sh) — lint + simulation runner.
- [report/final_report.md](report/final_report.md) — verification results and limits.

## Verification status

- **Directed Verilator suite** (`tb/tb_m68040.cpp`): **10 / 10 PASS**.
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**.
- **Yosys 0.33** (`read_verilog -sv; hierarchy -check; check`): **PASS**.
- **Open**: on-chip IEEE 754 FPU (`0xf200..0xf3ff`), full page-table walks (`PTEST`/ATC refills), formal properties, Yosys `synth` refactor, and real historical software regression.
