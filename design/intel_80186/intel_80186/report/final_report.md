# Intel 80186 Verification Report

## Summary

The native 68-pin `intel_80186_chip` (16-bit external data bus `AD15:0`, 6-byte prefetch queue, integrated clock/reset/ready, chip-select/wait-state, 3 timers, 2-channel DMA, and Master/iRMX 86 Slave PIC) passed lint, formal verification, independent-oracle hardware vector replay, directed 80186 delta checks, native pin-level peripheral verification, self-checking boot firmware, unchanged Microsoft MS-DOS 1.25 `DEBUG.COM`, Xezim UVM simulation, and Yosys generic synthesis.

## Verification Results

| Gate | Command / Suite | Result |
| --- | --- | --- |
| Verilator lint | `scripts/run_lint.sh` (`verilator --lint-only -Wall --top-module intel_80186_chip`) | PASS (`Verilator 5.054`, 0.476 s) |
| Formal (SBY) | `scripts/run_formal.sh` (`intel_80186_{alu,shift,cs,timers,dma,pic,biu,eu}.sby`) | PASS (`DONE (PASS, rc=0)` across all `bmc`, `prove`, and `cover` tasks) |
| Independent vectors (8086) | `scripts/run_vectors.sh` (`SingleStepTests/8086` @ `e71c68d215a6bb8c356bd4cb3842de3bef345ca9`) | PASS: **59,597** vectors (exact state, memory, ordered byte writes, post-instruction IP & next `NOP`; 3 skipped for TF-set/bootstrap overlap) |
| Independent vectors (80286) | `scripts/run_vectors.sh` (`SingleStepTests/80286` `v1_real_mode` @ `9cfe9fa10a10738dc41c9c3f7c3402ec052d6642`) | PASS: **8,974** vectors (exact state, memory, `FLAGS[15:12] == 4'hF`, next `NOP`; 26 skipped for TF-set/bootstrap overlap) |
| Directed 80186 delta | `scripts/run_vectors.sh` (`--delta`) | PASS: **39** exact register/memory/bus checks (`PUSHA`/`POPA`, `PUSH SP`, `PUSH imm16/8`, `IMUL imm16/8`, masked shifts, `ENTER`/`LEAVE`, nested `ENTER`, `BOUND` + INT 5, `#UD` INT 6, `REP INSB`/`OUTSB`) |
| Native peripherals | `scripts/run_peripherals.sh` (`--peripherals`) | PASS (reset/CLKOUT=`X1/2`, `QSMD#`, 1-cycle word write, `UCS#`, `HOLD`/`HLDA` tri-state, `ARDY`/`SRDY` wait states, DMA0 word transfer) |
| Boot firmware | `scripts/run_peripherals.sh` (`--monitor monitor_80186.bin`) | PASS (`sig=0x1860`, PH1–PH8: `RELREG` I/O↔Mem, 80186 ISA, CS/wait states, Timers 0/1/2 + `ALT=1` + `TMR IN1` gating, DMA0/1 + `DRQ1`, PIC Master priority/NMI+`DHLTH`/Cascade/`SFNM`/iRMX Slave, `HOLD`/`HLDA`, `LOCK#`) |
| Real software | `scripts/run_software.sh` (MS-DOS 1.25 `DEBUG.COM`, SHA-256 `217b59ff054a238ace99c51831e227c9edfe0c0c6925a51c99a2d0c6107402ef`) | PASS: **31,542** RTL instructions, **1,239** INT services (`r`, `e 100 b8 34 12 40 90`, `u 100 104`, `t`, `t`, `t`, `r`, `q`) |
| Xezim UVM | `scripts/run_sim.sh` (`xezim 0.11.7`) | PASS: **8/8** scenarios, `UVM_ERROR : 0`, `UVM_FATAL : 0` |
| Yosys synthesis | `scripts/run_synth.sh` (`proc; opt; memory; opt; check -assert`) | PASS: 0 `$dlatch` inferred (8 submodules, 156 local wires / 58 ports) |

## Vector Exclusions (`work/vector_selection.json`)

- **8086 corpus:** `80186 deliberately changes this 8086 opcode`: 40,000; `8086 SETMO alias is undefined on the 80186`: 6,114; `80186 masks shift counts to 5 bits (8086 uses 8)`: 4,433; `80186 raises #UD for FF /7 (8086 PUSH alias)`: 2,000; `8086 REP/MUL/DIV sign quirk not guaranteed on the 80186`: 33.
- **80286 real-mode corpus:** `RAM above the 80186 1 MiB address space`: 2,345; `exception-bearing 286 capture (286 vector/error-code semantics differ)`: 1,763.

## Bugs Found & Fixed During Pin-Level Verification

1. **BIU/DMA `T4` back-to-back race (`intel_80186_biu.sv`, `intel_80188_biu.sv`):** Launching a new DMA bus cycle directly on `T4` of a completing DMA cycle latched the previous FSM state/write buffer before `intel_80186_dma` updated on the `T4` edge. Fixed by gating DMA arbitration with `!((phase == T4) && cycle_is_dma)`.
2. **DMA TC interrupt pulse duration (`intel_80186_dma.sv`):** Clearing `dma_irq_pulse_o` unconditionally outside `else if (clk_en)` dropped the pulse on the `clk_en == 0` X1 half-cycle before `intel_80186_pic` sampled it. Fixed by clearing `dma_irq_pulse_o` only on reset and `clk_en` edges.

## Known Limitations & Environment Blockers

- Cycle-exact NMOS microcode clock counts and analog/electrical timing are outside the RTL contract (`spec/spec.md` assumptions `A1–A10`).
- `scripts/test_design_families.py` reports 2 pre-existing unrelated failures on `origin/main` (`am29331` missing README and `design/intel_8008` legacy path).
- GitHub Project metadata update / cross-repository issue transfer for `hevangel/ai_engineer#523` is blocked by integration token scope (`GraphQL: Resource not accessible by integration`).
