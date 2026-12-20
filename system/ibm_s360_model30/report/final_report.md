# IBM System/360 Model 30 (2030F) — Verification Report

- Date: 2026-12-07
- Owning issues: [ai_engineer#379](https://github.com/hevangel/ai_engineer/issues/379), [ai_engineer#393](https://github.com/hevangel/ai_engineer/issues/393)
- Scope: Complete functional RTL integration of the IBM System/360 Model 30 (2030F: 64 KiB core storage, 2030 Operator Control Panel, Channel 0 Multiplexer + Channel 1 Selector, and all six classic peripherals `0x00C`, `0x00D`, `0x00E`, `0x01F`, `0x180`, `0x190`).

## 1. Summary of implementation

- [`src/ibm_s360_model30.sv`](../src/ibm_s360_model30.sv): synthesizable system top-level reusing the shared chips from [`design/ibm_system360/src/`](../../../design/ibm_system360/src/):
  - `ibm_s360_cpu` (all 140 A22-6821-7 instructions, FPU, storage keys, channel subsystem, IPL).
  - 64 KiB core main storage (`MEM_WORDS = 16384` default, combinational read, synchronous byte write-enables, bounds-checked MANUAL front-panel `DISPLAY`/`ALTER` port).
  - 2030 Operator Control Panel sequencer (`SYSTEM RESET` preserving core storage, GPRs/FPRs, and 2540 hopper; `LOAD` IPL with 2-cycle `sys_reset` and failed-IPL `LOAD` lamp retention; `START`/`STOP` pause/resume without resetting CPU state; `INTERRUPT` key code `0x0040` latched while stopped; location `0x50` interval timer code `0x0080`; and `SYSTEM`/`MANUAL`/`WAIT`/`LOAD` lamps).
  - `ibm_s360_dev_mux #(.N_DEVS(6))` wiring `0x00C` (2540 Reader), `0x00D` (2540 Punch), `0x00E` (1403 Printer), `0x01F` (1052 Console), `0x180` (2400 Tape / 2803 CU), and `0x190` (2311 Disk / 2841 CU).
- [`host/server.py`](../host/server.py) & [`host/simulator.cpp`](../host/simulator.cpp): localhost-bound (`127.0.0.1` default) HTTP web front panel, host media bridge, and FST waveform capture with strict input/Origin/`Content-Type` validation and HTTP 409 conflict reporting.
- [`tb/tb_ibm_s360_model30.sv`](../tb/tb_ibm_s360_model30.sv): self-checking 5-test system suite (29 checks) exercising the 2030 Operator Control Panel, External Interruption, STOP/START resume, failed IPL, SYSTEM RESET hopper preservation, ALTER bounds check, and all three standalone IPL paths (Card IPL `0x00C`, Disk IPL `0x190`, Tape IPL `0x180`).

## 2. Measured verification results

All checks executed in `ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.69).

| Gate | Command | Result |
|---|---|---|
| Model 30 RTL & TB lint | `sh system/ibm_s360_model30/scripts/run_lint.sh` | **PASS** — 0 warnings (`Verilator -Wall`) across 15 RTL modules and `tb_ibm_s360_model30` |
| Model 30 system simulation | `sh system/ibm_s360_model30/scripts/run_sim.sh` | **PASS** — `IBM S360 MODEL 30 SYSTEM TESTS PASSED (29 checks)` in 0.009 s |
| Model 30 synthesis (Yosys) | `sh system/ibm_s360_model30/scripts/run_synth.sh` | **PASS** — `Found and reported 0 problems`, `no latches inferred`, **8,736 cells** (`MEM_WORDS=256` smoke synthesis covering full CPU, channel, 2030 panel, 6-slot mux, and all 6 peripherals) |
| Host simulator + FST build | `sh system/ibm_s360_model30/scripts/build.sh` | **PASS** — built `work/obj/Vibm_s360_model30` with Verilator `--trace-fst --trace-depth 2` |
| HTTP backend, media bridge, FST waveform & security | `python3 system/ibm_s360_model30/scripts/test_backend.py` | **PASS** — `IBM S360 MODEL 30 BACKEND & WAVEFORM TESTS PASSED (FST=14698 bytes)` (verified HTML UI, `ALTER`/`DISPLAY`/`START`/`WAIT`/`INTERRUPT`, Card/Disk/Tape IPL demos, `/waveform.fst` capture, injection 400, `Content-Type` 415, cross-origin 403, and 409 conflicts) |
| Owning design regression | `sh design/ibm_system360/scripts/run_lint.sh && sh design/ibm_system360/scripts/run_sim.sh && sh design/ibm_system360/scripts/run_diff.sh` | **PASS** — 0 warnings; `517` core checks, `34` peripheral checks, `12,010` FPU diff cases (0 mismatches), `5,700` CPU diff cases (0 mismatches) |

## 3. Known limits and next steps

- **No 2030 microcode / timing model**: this is an architectural functional Model 30 integration using the shared S/360 sequencer; CCROS microcode and 1.5 µs core timing belong to `#388`.
- **No historical OS boot regression yet**: BOS/360 / DOS/360 boot testing is tracked in `#429`.
