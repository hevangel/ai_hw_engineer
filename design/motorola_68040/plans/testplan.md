# Test Plan — Motorola MC68040

Directed self-checking Verilator C++ testbench (`tb/tb_m68040.cpp`):

1. `MOVEC` write/read `TC` (`0x003`), `ITT0` (`0x004`), `ITT1` (`0x005`), `DTT0` (`0x006`), `DTT1` (`0x007`), `MMUSR` (`0x805`), `URP` (`0x806`), `SRP` (`0x807`).
2. `MOVEC` `CAAR` (`0x802`) → Illegal Instruction (vector 4) via `VBR` (removed on MC68040).
3. `CINVA` / `CINVL` / `CPUSHA` (I, D, and both) update `icache_inv_cnt`, `dcache_inv_cnt`, `dcache_push_cnt`.
4. `CINV*` / `CPUSH*` in user mode → Privilege Violation (vector 8) via `VBR`.
5. `PFLUSH` / `PFLUSHA` / `PFLUSHAN` increment `atc_flush_cnt`; user mode traps to vector 8.
6. `MOVE16 (Ax)+, (Ay)+` copies 16 bytes big-endian and increments both `Ax` and `Ay` by 16.
7. `MOVE16 (Ax)+, (xxx).L` and `MOVE16 (xxx).L, (Ay)+` copy 16 bytes correctly.
8. Non-implemented Line-F (`0xf200`, FPU) → Line-F trap (vector 11) via `VBR`.
9. MC68020/68030 backward compatibility (`MULU.L`, scaled index `*8`, `RTD`).
