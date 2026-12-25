# Test Plan — Motorola MC68020

Directed self-checking Verilator C++ testbench (`tb/tb_m68020.cpp`):

1. `MOVEC` write/read `CACR`, `CAAR`, `MSP`, `ISP`.
2. `SR.M` stack pointer banking (`MSP` vs `ISP` vs `USP`).
3. Scaled index addressing (`*1`, `*2`, `*4`, `*8`) in `LEA`/`MOVE.L`.
4. `BRA.L` and `BSR.L` (32-bit positive and negative displacements).
5. `EXTB.L Dn` (positive, negative, zero) with `N/Z/V/C` flags.
6. `LINK.L An, #d32` + `UNLK`.
7. `MULU.L` 32→32 (no overflow and overflow), 32→64 (`Dh:Dl`).
8. `MULS.L` 32→32 (signed, overflow), 32→64 (`Dh:Dl`).
9. `DIVU.L` 32/32 → `Dq`/`Dr` and 64/32 (`Dr:Dq`).
10. `DIVS.L` 32/32 → `Dq`/`Dr` (negative dividend/divisor) and divide-by-zero (vector 5 via `VBR`).
11. MC68020 32-bit address bus access above 24-bit boundary (`0x12003000`).
12. MC68010/MC68000 backward compatibility (`VBR`, `RTD`, `MOVES`).
