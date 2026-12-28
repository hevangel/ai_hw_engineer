# Intel 8051 / MCS-51 Verification Report

## Summary

The parameterized `intel_8051_core` RTL covering **8051** (128B IRAM), **8031** (external program memory), and **8052** (256B IRAM + Timer 2 SFRs) passed Verilator lint, SymbiYosys formal verification (`bmc` + `cover`), MCS-51 simulation, and Yosys generic synthesis with zero inferred latches.

## Verification Results

| Gate | Command / Suite | Result |
| --- | --- | --- |
| Verilator lint | `scripts/run_lint.sh` (128B 8051/8031 and 256B 8052) | PASS |
| Formal (SBY) | `scripts/run_formal.sh` (`intel_8051.sby`, `memory_map`) | PASS (`DONE (PASS, rc=0)`, 4/4 covers reached) |
| MCS-51 simulation | `scripts/run_sim.sh` (`tb/tb_8051.cpp`) | PASS (`MUL AB`, `DIV AB`, Boolean bit processor, `MOVC`/`MOVX`, `LCALL`/`RET`, Timer 0 Mode 2 IRQ `000Bh` + `RETI`, UART TX/`TI` and RX IRQ `0023h`) |
| Yosys synthesis | `scripts/run_synth.sh` (`check -assert`) | PASS: **0 `$dlatch`** (10,364 wires, 33 ports, 11,136 cells) |

## Bugs Caught & Fixed During Verification

- **`RR A` (`8'h03`) shift direction** corrected to `{acc[0], acc[7:1]}` before simulation.
- **Testbench vector overlap** in `tb_8051.cpp`: placed Test 2 main at `0040h` via `LJMP 0040h` so the `000Bh` Timer 0 ISR does not overwrite `SETB TR0`.

## Known Limitations

- Single-cycle-per-phase synchronous Harvard timing abstracts 12-oscillator machine cycles (`spec/spec.md` `A1`).
- 8052 Timer 2 SFRs (`T2CON`, `RCAP2L/H`, `TL2/TH2`) are implemented for read/write; full capture/auto-reload waveform modes and BASIC-52/PAULMON monitor regressions remain follow-on work (`A3`, `A4`).
- GitHub Project metadata / cross-repo transfer for `hevangel/ai_engineer#475` is blocked by integration token scope.
