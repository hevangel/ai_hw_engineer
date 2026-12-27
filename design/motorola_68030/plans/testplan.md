# Test Plan — Motorola MC68030

Directed self-checking Verilator C++ testbench (`tb/tb_m68030.cpp`):

1. `PMOVE` write/read `TC` (32-bit).
2. `PMOVE` write/read `SRP` (64-bit, big-endian).
3. `PMOVE` write/read `CRP` (64-bit, big-endian).
4. `PMOVE` write/read `TT0` and `TT1` (32-bit).
5. `PMOVE` write/read `MMUSR` (16-bit).
6. `PFLUSHA` in supervisor mode increments `atc_flush_cnt`.
7. `PMOVE` in user mode → Privilege Violation (vector 8) via `VBR`.
8. `PFLUSHA` in user mode → Privilege Violation (vector 8) via `VBR`.
9. Non-PMMU Line-F opcode (`0xf200`) → Line-F trap (vector 11) via `VBR`.
10. `MOVEC` `CACR` with MC68030 data-cache control bits (`ED`, `FD`, `WA`, `DBE`).
11. MC68020 backward compatibility: scaled index `*8` + 32-bit bus + `MULU.L` 32×32→64.
