# IBM System/360 Model 30 (2030F) — Verification Report

- Date: 2026-12-02
- Owning issues: [ai_engineer#379](https://github.com/hevangel/ai_engineer/issues/379), [ai_engineer#393](https://github.com/hevangel/ai_engineer/issues/393)
- Scope: Complete functional RTL integration of the IBM System/360 Model 30 (2030F: 64 KiB core storage, 2030 Operator Control Panel, Channel 0 Multiplexer + Channel 1 Selector, and all six classic peripherals `0x00C`, `0x00D`, `0x00E`, `0x01F`, `0x180`, `0x190`).

## 1. Summary of implementation

- [`src/ibm_s360_model30.sv`](../src/ibm_s360_model30.sv): synthesizable system top-level reusing the shared chips from [`design/ibm_system360/src/`](../../../design/ibm_system360/src/):
  - `ibm_s360_cpu` (all 140 A22-6821-7 instructions, FPU, storage keys, channel subsystem, IPL).
  - 64 KiB core main storage (`MEM_WORDS = 16384` default, byte write-enables, MANUAL front-panel `DISPLAY`/`ALTER` port).
  - 2030 Operator Control Panel sequencer (`SYSTEM RESET` preserving core storage, `LOAD` IPL with 2-cycle reset/IPL handshake on `panel_load_unit`, `START`, `STOP`, `INTERRUPT` key + programmable interval timer, and `SYSTEM`/`MANUAL`/`WAIT`/`LOAD` lamps).
  - `ibm_s360_dev_mux #(.N_DEVS(6))` wiring `0x00C` (2540 Reader), `0x00D` (2540 Punch), `0x00E` (1403 Printer), `0x01F` (1052 Console), `0x180` (2400 Tape / 2803 CU), and `0x190` (2311 Disk / 2841 CU).
- Owning-design fix in [`design/ibm_system360/src/periph/ibm_s360_2540.sv`](../../../design/ibm_system360/src/periph/ibm_s360_2540.sv): added early-read card column drain (`idle_cnt_q == 3'd5` in `P_READ`) so a short read such as the 24-byte Card IPL implicit READ drains the remaining 56 columns of Card 1 and asserts `CE|DE` cleanly before Card 2 is read.
- [`tb/tb_ibm_s360_model30.sv`](../tb/tb_ibm_s360_model30.sv): self-checking 4-test system suite (18 checks) exercising the 2030 Operator Control Panel, External Interruption, and all three standalone IPL paths (Card IPL `0x00C`, Disk IPL `0x190`, Tape IPL `0x180`).

## 2. Measured verification results

All checks executed in `ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.69) from the `system/ibm-s360-model30` worktree.

| Gate | Command | Result |
|---|---|---|
| Model 30 RTL & TB lint | `sh system/ibm_s360_model30/scripts/run_lint.sh` | **PASS** — 0 warnings (`Verilator -Wall`) across 15 RTL modules and `tb_ibm_s360_model30` |
| Model 30 system simulation | `sh system/ibm_s360_model30/scripts/run_sim.sh` | **PASS** — `IBM S360 MODEL 30 SYSTEM TESTS PASSED (18 checks)` in 0.007 s (Front Panel + External Interrupt, Card IPL `0x00C` -> 1052 + 2540 Punch, Disk IPL `0x190` -> 2311 R3 -> 1403, Tape IPL `0x180` -> 1403 with Form Feed) |
| Model 30 synthesis (Yosys) | `sh system/ibm_s360_model30/scripts/run_synth.sh` | **PASS** — `Found and reported 0 problems`, `no latches inferred`, **8,278 cells** (`MEM_WORDS=256` smoke synthesis covering full CPU, channel, 2030 panel, 6-slot mux, and all 6 peripherals) |
| Host simulator + FST build | `sh system/ibm_s360_model30/scripts/build.sh` | **PASS** — built `work/obj/Vibm_s360_model30` with Verilator `--trace-fst --trace-depth 2` |
| HTTP backend, media bridge & FST waveform | `python3 system/ibm_s360_model30/scripts/test_backend.py` | **PASS** — `IBM S360 MODEL 30 BACKEND & WAVEFORM TESTS PASSED (FST=14244 bytes)` (verified HTML UI, `ALTER`/`DISPLAY`/`START`/`WAIT`/`INTERRUPT`, Card/Disk/Tape IPL demos, and `/waveform.fst` capture) |
| Owning design regression | `sh design/ibm_system360/scripts/run_lint.sh && sh design/ibm_system360/scripts/run_sim.sh` | **PASS** — 0 warnings; `IBM S360 M13 CORE TESTS PASSED (470 checks)` + `IBM S360 M15 PERIPHERAL TESTS PASSED (34 checks)` |

## 3. Defects caught during system integration

1. **2540 Card Reader early-read hang during Card IPL (`ibm_s360_2540.sv`)**: when the channel executed the 24-byte implicit IPL `READ` on an 80-column card, `ibm_s360_2540` waited indefinitely for `dev_rd_req` on bytes 24..79 instead of draining the remaining columns and firing `CE|DE`. Fixed in `design/ibm_system360/src/periph/ibm_s360_2540.sv` and re-verified against both the owning design and Model 30 system regressions.
2. **Testbench active-region race on panel pulses (`tb_ibm_s360_model30.sv`)**: deasserting `panel_start`/`panel_ext_int` on the same `@(posedge clk)` delta caused Verilator to sample `0`. Fixed by deasserting 1 ns after `@(posedge clk)`.

## 4. Known limits and next steps

- **No 2030 microcode / timing model**: this is an architectural functional Model 30 integration using the shared S/360 sequencer; CCROS microcode and 1.5 µs core timing belong to `#388`.
- **No browser web front panel / waveform UI yet**: `host/` and `assets/web-interface-waveform.jpg` are tracked for the next increment (`#413`).
- **No historical OS boot regression yet**: BOS/360 / DOS/360 boot testing is tracked in `#429`.
