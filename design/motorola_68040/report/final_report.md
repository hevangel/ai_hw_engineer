# Final Design Report — Motorola MC68040

## 1. Executive Summary

The Motorola MC68040 architectural core (`src/motorola_68040.sv`) extends
the merged MC68030 core (PR #744) with MC68040 `MOVEC` MMU registers
(`TC`, `ITT0/1`, `DTT0/1`, `MMUSR`, `URP`, `SRP`, removing `CAAR`),
privileged `CINV*`/`CPUSH*` cache control, privileged `PFLUSH*` ATC
flushing, and `MOVE16` 16-byte block transfers.

- **Directed Verilator testbench** (`tb/tb_m68040.cpp`): **10 / 10 PASS**
- **Verilator lint** (`--lint-only -Wall -Wno-UNUSEDSIGNAL`): **PASS**
- **Yosys 0.33** (`read_verilog -sv; hierarchy -check -top motorola_68040; check`): **PASS**

## 2. Verified MC68040 features

| # | Test | Result |
|---:|---|---|
| 1 | `MOVEC` write `TC`, `ITT0/1`, `DTT0/1`, `MMUSR`, `URP`, `SRP` | PASS |
| 2 | `MOVEC CAAR` removed → Illegal Instruction (vec 4) via `VBR` | PASS |
| 3 | `CINVA`/`CPUSHA` update I/D invalidate and push counters | PASS |
| 4 | `CPUSHA` user mode → Privilege Violation (vec 8) via `VBR` | PASS |
| 5 | `PFLUSHA`/`PFLUSHAN` increment ATC flush counter | PASS |
| 6 | `PFLUSHA` user mode → Privilege Violation (vec 8) via `VBR` | PASS |
| 7 | `MOVE16 (A0)+, (A1)+` copies 16 bytes and advances both regs | PASS |
| 8 | `MOVE16 (A0)+, (xxx).L` and `(xxx).L, (A1)+` over 32-bit addr | PASS |
| 9 | FPU Line-F (`0xf200`) → Line-F trap (vec 11) via `VBR` | PASS |
| 10 | MC68020/68030 compat: scaled index (`*8`) + `MULU.L` 32×32→64 | PASS |

## 3. Reproduction

```sh
sh design/motorola_68040/scripts/run_all.sh
```

## 4. Open items

- On-chip IEEE 754 FPU (`0xf200..0xf3ff`) is scoped out and traps as Line-F (vector 11).
- Multi-level page-table walks (`PTEST`/ATC miss refills) are scoped out.
- Dual 4 KB I/D caches are architecturally transparent on the functional transaction bus.
- Yosys 0.33 full `proc`/`synth` remains open pending splitting the single `always_ff` ALU helpers into combinational submodules.
- Formal properties (`formal/`) and a real historical software regression remain open before final sign-off.
