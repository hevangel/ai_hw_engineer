# Implementation Plan — Motorola MC68030

1. Copy `motorola_68020.sv` to `src/motorola_68030.sv` and rename module to `motorola_68030`.
2. Add PMMU registers: `mmu_tc` (32-bit), `mmu_srp` (64-bit), `mmu_crp` (64-bit), `mmu_tt0` (32-bit), `mmu_tt1` (32-bit), `mmu_sr` (16-bit), `atc_flush_cnt` (8-bit).
3. Decode Line-F `1111_000_000_xxxxxx` (`0xf000..0xf03f`) for privileged `PMOVE` and `PFLUSHA`; trap to vector 8 when `SR.S == 0`, or vector 11 (Line-F) for other Line-F opcodes.
4. Implement `S_PMMU_EXT` / `S_PMMU_EXEC` / `S_PMMU_RD2` / `S_PMMU_WR2` supporting 16-bit (`MMUSR`), 32-bit (`TC`, `TT0`, `TT1`), and 64-bit (`SRP`, `CRP`) `PMOVE` transfers.
5. Write self-checking Verilator C++ testbench (`tb/tb_m68030.cpp`) covering `PMOVE` (all 6 registers read/write), `PFLUSHA`, privilege violation traps, Line-F trap on non-PMMU opcodes, `CACR` data-cache bits, and MC68020/68010/68000 backward compatibility.
6. Verify with Verilator lint, Verilator simulation, and Yosys hierarchy check.
