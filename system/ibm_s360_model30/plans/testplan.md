# IBM System/360 Model 30 — Verification Plan

## 1. Verification Gates

1. **Strict RTL & Testbench Lint (`scripts/run_lint.sh`)**:
   - `verilator --lint-only -Wall` on `ibm_s360_model30` (with all reused RTL from `design/ibm_system360/src/`) and `tb_ibm_s360_model30.sv`. Zero warnings allowed.
2. **Self-Checking System Simulation (`scripts/run_sim.sh`)**:
   - **Test 1 — Operator Front Panel & External Interrupt**:
     - Enter MANUAL mode, `ALTER` a S/360 program + External New PSW into core storage via front panel, verify `DISPLAY` readback, press `START`, verify `lamp_system`, press `INTERRUPT` key, verify External Interruption (`0x18`/`0x58`, code `0x0040`) wakes Wait State and writes sentinel to core storage.
   - **Test 2 — Card IPL (`0x00C`) -> 1052 Console (`0x01F`) + 2540 Punch (`0x00D`)**:
     - Load a 2-card deck into the 2540 Reader (Card 1 = IPL PSW + IPL CCW1; Card 2 = S/360 program).
     - Press front-panel `LOAD` with `panel_load_unit = 11'h00C`.
     - Verify `0x000C` stored at `0x02..0x03`, booted program echoes `"CARD"` to 1052 Console (`0x01F`) with Auto-CR and punches an 80-byte card on 2540 Punch (`0x00D`).
   - **Test 3 — Disk IPL (`0x190`) -> 2311 CKD Read + 1403 Report (`0x00E`)**:
     - Press front-panel `LOAD` with `panel_load_unit = 11'h190`.
     - Booted monitor reads Cyl 0 Head 0 R3 (`"M30DISK!"`) from 2311 (`0x190`) and prints the 8-byte record on the 1403 Line Printer (`0x00E`) with Space 1.
   - **Test 4 — Tape IPL (`0x180`) -> 1403 Line Printer (`0x00E`)**:
     - Press front-panel `LOAD` with `panel_load_unit = 11'h180`.
     - Booted AWS-tape program prints `"S360/30!"` on the 1403 Line Printer (`0x00E`) with Form Feed (Skip Ch 1).
   - **Test 5 — Operator Panel Edge Cases**:
     - Verify `ALTER`/`DISPLAY` out-of-range bounds check (no aliasing), failed `LOAD` retaining `lamp_load=1`, `STOP`/`START` resuming without resetting PSW/GPRs, `INTERRUPT` key latched while stopped (`0x0040`), and `SYSTEM RESET` preserving the 2540 card hopper.
3. **Host Backend, Waveform Capture & Security (`scripts/test_backend.py`)**:
   - End-to-end HTTP API tests covering Card/Disk/Tape IPL demos, FST waveform capture, command-injection rejection (HTTP 400), `Content-Type` enforcement (HTTP 415), same-origin `Origin` enforcement (HTTP 403), and HTTP 409 conflict reporting for `ALTER` while running and 2540 hopper overflow.
4. **Synthesis & Latch Check (`scripts/run_synth.sh`)**:
   - Yosys synthesis of `ibm_s360_model30` (`MEM_WORDS = 256` smoke override for fast structural synthesis) verifying `Found and reported 0 problems` and `no latches inferred`.
