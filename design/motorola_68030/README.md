# Motorola MC68030

The MC68030 (1987) integrates an enhanced MC68020 32-bit core with an
on-chip **Paged Memory Management Unit (PMMU)** (a subset of the
MC68851), separate 256-byte instruction and data caches controlled via
`CACR`, and synchronous burst-mode bus support.

Motorola announced the MC68030 in **1987** (see the
[MC68030 history](https://en.wikipedia.org/wiki/Motorola_68030)). The
core extends this repository's MC68020 implementation
(`design/motorola_68020/src/motorola_68020.sv`, PR #734).

## This design

- [spec/spec.md](spec/spec.md) — MC68030 architectural contract and assumption ledger.
- [plans/implementation_plan.md](plans/implementation_plan.md) — implementation steps.
- [plans/testplan.md](plans/testplan.md) — directed self-checking verification plan.
- [src/motorola_68030.sv](src/motorola_68030.sv) — MC68030 RTL core with on-chip PMMU registers.
- [tb/tb_m68030.cpp](tb/tb_m68030.cpp) — Verilator C++ testbench (11 / 11 PASS).
- [scripts/run_all.sh](scripts/run_all.sh) — lint + simulation runner.
- [report/final_report.md](report/final_report.md) — verification results and limits.

## Verification status

- **Directed Verilator suite** (`tb/tb_m68030.cpp`): **11 / 11 PASS**.
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**.
- **Yosys 0.33** (`read_verilog -sv; hierarchy -check; check`): **PASS**.
- **Open**: multi-level page-table walks (`PTEST`/`PLOAD`/ATC refills), full-format/memory-indirect extension words, `BF*`/`CAS`/`CHK2`, formal properties, Yosys `synth` refactor, and real historical software regression.
