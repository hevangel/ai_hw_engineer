# Implementation Plan — AMD Am29050

1. Implement standalone IEEE-754 SP/DP FPU (`src/amd_am29050_fpu.sv`) with 4×64-bit accumulators and iterative `FDIV`/`DDIV`/`SQRT`, verified standalone against an independent Python IEEE-754 oracle (`scripts/generate_fpu_oracle.py`, 957 vectors).
2. Implement 1 KB 2-way BTC (`src/amd_am29050_btc.sv`).
3. Derive `src/amd_am29050.sv` from the Am29000 core, integrating the FPU, 1 KB BTC, RMU0/RMU1, Monitor Mode (`RSN`/`SPC0..2`), Hardware Instruction Breakpoints (`IBA0..1`/`IBC0..1`), Condition Code Accumulator (`gr2`/`gr3`), and `CFG.PRL = 8'h20`.
4. Verify with Verilator lint, SBY (`bmc`/`prove`/`cover`), standalone FPU + 4-stage CPU simulation (including Am29050 FPU/RMU/IBP/Monitor/CC tests and authentic 1997 G11 boot ROM), and Yosys synthesis (`check -assert`).
