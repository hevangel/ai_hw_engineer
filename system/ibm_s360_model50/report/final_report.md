# IBM System/360 Model 50 (2050G) — Verification Report

- Date: 2026-12-07
- Owning issues: [ai_engineer#379](https://github.com/hevangel/ai_engineer/issues/379), [ai_engineer#396](https://github.com/hevangel/ai_engineer/issues/396)
- Scope: Complete functional RTL integration of the IBM System/360 Model 50 (2050G: 128 KiB core storage, 64 storage-key blocks, 2050 Operator Control Panel, Channel 0 Multiplexer + Selector Channels 1 & 2, and eight classic peripherals `0x00C`, `0x00D`, `0x00E`, `0x01F`, `0x190`, `0x191`, `0x280`, `0x281`).

## 1. Summary of implementation

- [`src/ibm_s360_model50.sv`](../src/ibm_s360_model50.sv): synthesizable system top-level reusing the shared chips from [`design/ibm_system360/src/`](../../../design/ibm_system360/src/):
  - `ibm_s360_cpu #(.MEM_SIZE_BYTES(24'h02_0000))` (all 140 A22-6821-7 instructions, FPU, 64 storage-key blocks covering 128 KiB, channel subsystem, IPL).
  - 128 KiB core main storage (`MEM_WORDS = 32768` default, combinational read, synchronous byte write-enables, bounds-checked MANUAL front-panel `DISPLAY`/`ALTER` port).
  - 2050 Operator Control Panel sequencer (`SYSTEM RESET` preserving core storage, GPRs/FPRs, and 2540 hopper; `LOAD` IPL with 2-cycle `sys_reset` and failed-IPL `LOAD` lamp retention; `START`/`STOP` pause/resume without resetting CPU state; `INTERRUPT` key code `0x0040` latched while stopped; location `0x50` interval timer code `0x0080`; and `SYSTEM`/`MANUAL`/`WAIT`/`LOAD` lamps).
  - `ibm_s360_dev_mux #(.N_DEVS(8))` wiring Channel 0 (`0x00C` 2540 Reader, `0x00D` 2540 Punch, `0x00E` 1403 Printer, `0x01F` 1052 Console), Channel 1 (`0x190` 2311 Disk 0 `SYSRES`, `0x191` 2311 Disk 1 `WORK01`), and Channel 2 (`0x280` 2400 Tape 0, `0x281` 2400 Tape 1).
- [`tb/tb_ibm_s360_model50.sv`](../tb/tb_ibm_s360_model50.sv): self-checking 4-test system suite (19 checks) exercising 128 KiB upper-core execution (`0x018000`), bounds checks (`0x020000`), `STOP`/`START` resume, `INTERRUPT` key (`0x0040`), Selector Channel 1 dual-disk IPL & disk-to-disk copy (`0x190` -> `0x191` -> 1403), Selector Channel 2 dual-tape IPL & tape-to-tape copy (`0x280` -> `0x281` -> 1052), Card IPL (`0x00C` -> 2540 Punch), and failed IPL (`0x299`).

## 2. Measured verification results

All checks executed in `ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.69).

| Gate | Command | Result |
|---|---|---|
| Model 50 RTL & TB lint | `sh system/ibm_s360_model50/scripts/run_lint.sh` | **PASS** — 0 warnings (`Verilator -Wall`) across 15 RTL modules and `tb_ibm_s360_model50` |
| Model 50 system simulation | `sh system/ibm_s360_model50/scripts/run_sim.sh` | **PASS** — `IBM S360 MODEL 50 SYSTEM TESTS PASSED (19 checks)` in 0.013 s |
| Model 50 synthesis (Yosys) | `sh system/ibm_s360_model50/scripts/run_synth.sh` | **PASS** — `Found and reported 0 problems`, `no latches inferred`, **9,716 cells** (`MEM_WORDS=256` smoke synthesis covering full CPU, channel, 2050 panel, 8-slot mux, and all 8 peripherals) |

## 3. Known limits and next steps

- **No 2050 ROS microcode / timing model**: this is an architectural functional Model 50 integration using the shared S/360 sequencer; 2050 ROS microcode and 2.0 µs core timing belong to `#388`.
- **No browser web front panel / waveform UI yet**: tracked for a follow-up increment.
- **No historical OS boot regression yet**: DOS/360 and OS/360 PCP/MFT boot testing are tracked in `#431` and `#432`.
