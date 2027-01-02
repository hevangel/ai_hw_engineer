# Motorola MC68060 Test Plan

Directed Verilator C++ suite (`tb/tb_m68060.cpp`):
1. `MOVEC PCR` default read (`0x04300100`), write `0xffffffff`, read back (`0x04300183`).
2. `MOVEC BUSCR` (`0x008`) write and read back.
3. `MOVEC` removed registers (`CAAR 0x802`, `MSP 0x803`, `ISP 0x804`, `MMUSR 0x805`) all trap to Illegal Instruction (vector 4) via `VBR`.
4. `PLPAR (A0)` and `PLPAW (A1)` in supervisor mode increment `plpa_cnt` and preserve `An`.
5. `PLPAR` in user mode traps to Privilege Violation (vector 8) via `VBR`.
6. `LPSTOP #$3300` latches `lpstop_q=1` and updates `SR=0x2300` (`M` bit forced to `0`).
7. `LPSTOP` in user mode traps to Privilege Violation (vector 8) via `VBR`.
8. `LPSTOP` with invalid extension word (`0x0000`) traps to Illegal Instruction (vector 4) via `VBR`.
9. MC68040 compatibility: `CPUSHA BC`, `PFLUSHA`, and `MOVE16 (A0)+, (A1)+`.
10. Unimplemented FPU Line-F (`0xf200`) traps to vector 11 via `VBR`.

Static checks:
- `verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME`
- `yosys -Q -q -p "read_verilog -sv ...; hierarchy -check -top motorola_68060; check"`
