# Implementation Plan — Motorola MC68040

1. Copy `design/motorola_68030/src/motorola_68030.sv` to `src/motorola_68040.sv` and rename module to `motorola_68040`.
2. Add MC68040 control registers: `itt0`, `itt1`, `dtt0`, `dtt1`, `urp`, `srp40`, `icache_inv_cnt`, `dcache_inv_cnt`, `dcache_push_cnt`, and `MOVE16` working registers (`m16_src`, `m16_dst`, `m16_cnt`).
3. Update `MOVEC` (`S_MOVEC_EXT`) to support `TC` (`0x003`), `ITT0` (`0x004`), `ITT1` (`0x005`), `DTT0` (`0x006`), `DTT1` (`0x007`), `MMUSR` (`0x805`), `URP` (`0x806`), `SRP` (`0x807`), and remove `CAAR` (`0x802` → Illegal Instruction vector 4).
4. Update Line-F decode (`4'hf`) to handle:
   - `0xf400..0xf4ff`: privileged `CINVL`/`CINVP`/`CINVA`/`CPUSHL`/`CPUSHP`/`CPUSHA`.
   - `0xf500..0xf51f`: privileged `PFLUSHN`/`PFLUSH`/`PFLUSHAN`/`PFLUSHA`.
   - `0xf600..0xf627`: `MOVE16` (16-byte block copy, 4×32-bit big-endian).
5. Write self-checking Verilator C++ testbench (`tb/tb_m68040.cpp`) covering every MC68040 feature and regression checks.
6. Verify with Verilator lint, Verilator simulation, and Yosys hierarchy check.
