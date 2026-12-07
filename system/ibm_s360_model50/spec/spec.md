# IBM System/360 Model 50 (2050G) — System Specification

- Owning issues: [ai_engineer#379](https://github.com/hevangel/ai_engineer/issues/379), [ai_engineer#396](https://github.com/hevangel/ai_engineer/issues/396)
- Status: **Functional RTL system integration** (shared S/360 architectural CPU + 3-channel I/O subsystem + 128 KiB core storage + 8-device Model 50 I/O configuration + 2050 operator control panel).

## 1. Target Machine & Historical Scope

The **IBM System/360 Model 50** (IBM 2050 Processing Unit) was announced on **7 April 1964** and first delivered in **1965** as the mid-range general-purpose System/360 workhorse (32-bit internal datapath, 2.0 µs core storage cycle, ROS microprogrammed control store; shipping memory models 2050F 64 KiB, **2050G 128 KiB**, 2050H 256 KiB, 2050I 512 KiB; up to one multiplexer channel and three selector channels; IBM Form A22-6898).

This reconstruction models a **2050G (128 KiB core storage, 64 × 2 KiB storage-protection blocks)** functional system built from the verified shared chips in [`design/ibm_system360/`](../../../design/ibm_system360/):

| Subsystem | Module (reused from `design/ibm_system360/`) | Unit Address | Channel | Role |
|---|---|---|---|---|
| Processing Unit + Channels | `ibm_s360_cpu` (`MEM_SIZE_BYTES = 24'h02_0000`) | — | Ch 0, 1, 2 | Full 140-instruction A22-6821-7 ISA, 64 storage-key blocks (128 KiB), channel DMA, I/O & external interruptions, standalone IPL |
| Core Main Storage | Internal `MEM_WORDS × 32-bit` RAM (`MEM_WORDS = 32768` default, combinational read, synchronous byte-enable write) | `0x000000`–`0x01FFFF` | — | 128 KiB byte-addressable core storage with bounds-checked front-panel examine/deposit port |
| Channel Device Multiplexer | `ibm_s360_dev_mux` (`N_DEVS = 8`) | Channels 0, 1, 2 | Ch 0–2 | Address decode, `io_chan_present[6:0] = 7'b000_0111`, one-hot command/DMA fan-out, latched status return |
| IBM 2540 Card Reader | `ibm_s360_2540` (`IS_PUNCH = 0`) | `0x00C` | Ch 0 (Mux) | 80-column card reader, EOF Unit Exception, Card IPL source |
| IBM 2540 Card Punch | `ibm_s360_2540` (`IS_PUNCH = 1`) | `0x00D` | Ch 0 (Mux) | 80-column card punch output stream |
| IBM 1403-N1 Line Printer | `ibm_s360_1403` | `0x00E` | Ch 0 (Mux) | EBCDIC print stream + carriage control (Space 0–3, Skip Ch 1–12) |
| IBM 1052-7 Operator Console | `ibm_s360_1052` | `0x01F` | Ch 0 (Mux) | Printer-keyboard console (Write, Write+CR, Read Inquiry, Audible Alarm, Sense) |
| IBM 2311 Disk Drive #0 (`SYSRES`) | `ibm_s360_2311` | `0x190` | Ch 1 (Sel 1) | CKD system residence disk (Seek, Search ID + TIC, Read/Write Data, Read Home Address, Set File Mask, Disk IPL) |
| IBM 2311 Disk Drive #1 (`WORK01`) | `ibm_s360_2311` | `0x191` | Ch 1 (Sel 1) | CKD secondary/work disk on Selector Channel 1 |
| IBM 2400 Magnetic Tape #0 | `ibm_s360_2400` | `0x280` | Ch 2 (Sel 2) | AWS-format magnetic tape on Selector Channel 2 (Write, Read, Read Backward, WTM, Rewind, BSB/BSF/FSB/FSF, Tape IPL) |
| IBM 2400 Magnetic Tape #1 | `ibm_s360_2400` | `0x281` | Ch 2 (Sel 2) | Secondary AWS-format magnetic tape on Selector Channel 2 (tape-to-tape workflows) |
| 2050 Operator Control Panel | `ibm_s360_model50` panel controller | Front Panel | — | `SYSTEM RESET`, `LOAD` (IPL) + `LOAD UNIT` switches, `START`, `STOP`, `DISPLAY`/`ALTER` across 128 KiB, `INTERRUPT` key (`0x0040`), live status lamps |

## 2. Clocks, Reset, and Panel Control

- **Single synchronous clock**: `clk`, synchronous active-low reset `rst_n`.
- **SYSTEM RESET (`panel_sys_reset_pulse`)**: Asserts `sys_reset` to CPU, channel, and peripherals without erasing 128 KiB core storage, GPRs/FPRs, or the 2540 card reader hopper (A22-6821-7 p. 125).
- **LOAD / IPL (`panel_load_pulse` + `panel_load_unit[10:0]`)**: Asserts a 2-cycle `sys_reset` to clear active device operations, then triggers `ibm_s360_cpu.ipl_req` on `panel_load_unit` (`0x00C`, `0x190`, `0x191`, `0x280`, or `0x281`). `lamp_load` stays illuminated while IPL runs or if IPL fails (p. 123).
- **START / STOP**: `STOP` asserts `stop_req` to pause at the next instruction boundary without altering PSW/GPRs; `START` resumes cleanly (p. 125).
- **INTERRUPT key & Interval Timer**: `panel_ext_int_pulse` drives `ext_int_key_req` (code `0x0040`, latched while stopped); the interval timer decrements core location `0x0050` by `0x0000_0100` every `TIMER_PERIOD` cycles and fires `ext_timer_req` (code `0x0080`) on bit-31 `0 -> 1` transition (p. 82).
- **DISPLAY / ALTER**: Bounds-checked against `MEM_SIZE_BYTES` (`0x02_0000` = 128 KiB) and word alignment (`panel_addr[1:0] == 2'b00`); `ALTER` is permitted only in `MANUAL` state.

## 3. Provenance, Licensing, and Non-Goals

- **Primary references**: IBM System/360 Principles of Operation (A22-6821-7), IBM System/360 Model 50 Functional Characteristics (A22-6898), IBM 2841/2311 (A26-5988), IBM 2400/2803 (A22-6862); full ledger in [`design/ibm_system360/spec/sources.md`](../../../design/ibm_system360/spec/sources.md).
- **No copyrighted IBM code or OS media is committed**: all test programs in `tb/tb_ibm_s360_model50.sv` are hand-assembled original programs written for this repository.
- **Explicit non-goals in this milestone**:
  - No 2050 ROS microcode or 2.0 µs core timing claim (`#388`).
  - No browser web front panel / host UI yet (tracked as follow-up; documented honestly in `README.md`).
  - No historical DOS/360 or OS/360 boot claim yet (`#431`, `#432`).
