# IBM System/360 Model 50 (2050G) — Verification Plan

## Verification Gates

1. **Strict RTL & Testbench Lint (`scripts/run_lint.sh`)**:
   - `verilator --lint-only -Wall` on `ibm_s360_model50` (and all reused RTL from `design/ibm_system360/src/`) and `tb_ibm_s360_model50.sv`. Zero warnings allowed.
2. **Self-Checking System Simulation (`scripts/run_sim.sh`)**:
   - **Test 1 — 128 KiB Core Storage, Bounds Check, STOP/START & INTERRUPT (`0x0040`)**:
     - Verify `ALTER`/`DISPLAY` at `0x018000` (upper 64 KiB), non-aliasing of out-of-range `0x020000`, execution of instructions fetched from `0x018000`, `STOP`/`START` preserving GPRs/PSW, and `INTERRUPT` key (`0x0040`) waking WAIT state.
   - **Test 2 — Selector Channel 1 Dual-Disk IPL (`0x190` -> `0x191` -> 1403 `0x00E`)**:
     - Standalone Disk IPL from `0x190` (`SYSRES`) boots a program that reads `"M50DISK!"` from `0x190` R3, writes it to `0x191` (`WORK01`), reads it back from `0x191`, and prints `"M50DISK!"` on the 1403 Line Printer (`0x00E`).
   - **Test 3 — Selector Channel 2 Dual-Tape IPL (`0x280` -> `0x281` -> 1052 `0x01F`)**:
     - Standalone Tape IPL from `0x280` (Channel 2) boots a program that writes `"S360/50!"` to Tape Drive #1 (`0x281`), rewinds `0x281`, reads it back into upper core (`0x012000`), and echoes `"S360/50!"` on the 1052 Console (`0x01F`).
   - **Test 4 — Card IPL (`0x00C`) -> 2540 Punch (`0x00D`) & Failed IPL (`0x299`)**:
     - Verify Card IPL punches an 80-byte card on `0x00D`, and failed `LOAD` on absent unit `0x299` retains `lamp_load=1` and `lamp_system=0`.
3. **Synthesis & Latch Check (`scripts/run_synth.sh`)**:
   - Yosys synthesis of `ibm_s360_model50` (`MEM_WORDS = 256` smoke override) verifying `Found and reported 0 problems` and `no latches inferred`.
