# IBM System/360 Model 50 (2050G) — Implementation Plan

1. **System Top-Level (`src/ibm_s360_model50.sv`)**:
   - Instantiate `ibm_s360_cpu #(.MEM_SIZE_BYTES(MEM_SIZE_BYTES))` with default `MEM_WORDS = 32768` (128 KiB = `24'h02_0000`, matching all 64 storage-key blocks of 2 KiB each).
   - Wire `ibm_s360_dev_mux #(.N_DEVS(8))` across three channels:
     - Channel 0 (Multiplexer): `0x00C` (2540 Reader), `0x00D` (2540 Punch), `0x00E` (1403 Printer), `0x01F` (1052 Console).
     - Channel 1 (Selector 1): `0x190` (2311 Disk 0 `SYSRES`), `0x191` (2311 Disk 1 `WORK01`).
     - Channel 2 (Selector 2): `0x280` (2400 Tape 0), `0x281` (2400 Tape 1).
   - Implement the 2050 Operator Control Panel (`SYSTEM RESET`, `LOAD` with 2-cycle `sys_reset`, `START`/`STOP` pause/resume, `INTERRUPT` key `0x0040`, location `0x50` interval timer `0x0080`, bounds-checked 128 KiB `DISPLAY`/`ALTER`, and `SYSTEM`/`MANUAL`/`WAIT`/`LOAD` lamps).
2. **Self-Checking System Testbench (`tb/tb_ibm_s360_model50.sv`)**:
   - Exercise upper 64 KiB–128 KiB core addressing (`0x018000`) & bounds check (`0x020000`), `STOP`/`START` resume, `INTERRUPT` key (`0x0040`), dual-disk `SYSRES` (`0x190`) IPL + disk-to-disk copy to `WORK01` (`0x191`) + 1403 print, dual-tape Channel 2 (`0x280`) IPL + tape-to-tape copy to `0x281` + Rewind/Read + 1052 console echo, Card IPL (`0x00C`) -> 2540 punch (`0x00D`), and failed-IPL `LOAD` lamp retention.
3. **Verification Scripts (`scripts/`)**:
   - `run_lint.sh` (`verilator --lint-only -Wall`), `run_sim.sh` (Verilator binary sim), `run_synth.sh` (Yosys `MEM_WORDS=256` smoke synthesis + zero-latch check), `run_all.sh`.
4. **Documentation & Index**:
   - Record measured results in `report/final_report.md`, complete `README.md`, and add Model 50 to `system/README.md`.
