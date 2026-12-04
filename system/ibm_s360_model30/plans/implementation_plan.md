# IBM System/360 Model 30 — Implementation Plan

## 1. Objectives

Assemble a complete, synthesizable, self-checking **IBM System/360 Model 30 (2030F)** system top-level (`src/ibm_s360_model30.sv`) that wires together the shared CPU/channel engine and all five peripheral controllers from `design/ibm_system360/src/`, adding:

1. **64 KiB Core Main Storage** (`MEM_WORDS = 16384` default, parameterized down to `256` for fast Yosys synthesis smoke checks) with byte write-enables and a front-panel `DISPLAY`/`ALTER` port.
2. **6-Device Channel Configuration** (`ibm_s360_dev_mux #(.N_DEVS(6))`):
   - Channel 0 (Multiplexer): `0x00C` (2540 Reader), `0x00D` (2540 Punch), `0x00E` (1403 Printer), `0x01F` (1052 Console).
   - Channel 1 (Selector 1): `0x180` (2400 Tape / 2803 CU), `0x190` (2311 Disk / 2841 CU).
3. **2030 Operator Control Panel Controller**:
   - `SYSTEM RESET`, `LOAD` (IPL from any configured Load Unit), `START`, `STOP` (reset-hold manual mode for core examine/deposit), `DISPLAY`/`ALTER` core storage, `INTERRUPT` key, programmable interval timer, and live 2030 panel lamps (`lamp_system`, `lamp_manual`, `lamp_wait`, `lamp_load`, `lamp_int`).
4. **End-to-End System Verification**:
   - `tb/tb_ibm_s360_model30.sv` exercising all 6 devices, front-panel `ALTER`/`DISPLAY`/`START`/`INTERRUPT`, and **all three standalone IPL paths** (Card IPL `0x00C`, Disk IPL `0x190`, and Tape IPL `0x180`).
   - Verification scripts (`scripts/run_lint.sh`, `scripts/run_sim.sh`, `scripts/run_synth.sh`, `scripts/run_all.sh`).

## 2. Future Increments

- **Web front panel & host media bridge** (`host/`, `#413`): Verilator C++ harness + HTTP/WebSocket server exposing the 2030 roller-switch console, 1052 terminal, 1403 paper feed, 2540 card deck, 2311 CKD disk image, 2400 AWS tape image, and Surfer/waveform capture.
- **2030 microcode / timing model** (`#388`) and **DOS/360 / BOS/360 boot regression** (`#429`).
