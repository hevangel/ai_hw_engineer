# IBM System/360 Model 30 (2030F) — System Specification

- Owning issues: [ai_engineer#379](https://github.com/hevangel/ai_engineer/issues/379), [ai_engineer#393](https://github.com/hevangel/ai_engineer/issues/393)
- Status: **First functional RTL system integration** (shared S/360 architectural CPU + Channel Subsystem + complete 6-device Model 30 I/O configuration + 2030 operator control panel).

## 1. Target Machine & Historical Scope

The **IBM System/360 Model 30** (IBM 2030 Processing Unit) was announced on **7 April 1964** and first delivered in **1965** as the entry-level general-purpose member of the System/360 family (Model 30E: 32 KiB, Model 30F: 64 KiB core storage; 1.5 µs core cycle; microcoded CCROS control storage).

This reconstruction models a **2030F (64 KiB core storage)** functional system built from the verified shared chips in [`design/ibm_system360/`](../../../design/ibm_system360/):

| Subsystem | Module (reused from `design/ibm_system360/`) | Unit Address | Role |
|---|---|---|---|
| Processing Unit + Channels | `ibm_s360_cpu` (`ibm_s360_alu`, `ibm_s360_addr`, `ibm_s360_psw`, `ibm_s360_fpu`, `ibm_s360_channel`) | — | Full 140-instruction A22-6821-7 ISA, storage protection keys, channel DMA, I/O & external interruptions, standalone IPL |
| Core Main Storage | Internal `MEM_WORDS × 32-bit` RAM (`MEM_SIZE_BYTES = 65536` default, combinational read, synchronous byte-enable write) | `0x000000`–`0x00FFFF` | 64 KiB byte-addressable core storage with front-panel examine/deposit port (bounds-checked) |
| Channel Device Multiplexer | `ibm_s360_dev_mux` (`N_DEVS = 6`) | Channels 0 & 1 | Address decode, `io_chan_present[6:0]`, one-hot command/DMA fan-out, latched status return |
| IBM 2540 Card Reader | `ibm_s360_2540` (`IS_PUNCH = 0`) | `0x00C` (Ch 0) | 80-column card reader, EOF Unit Exception, Card IPL source |
| IBM 2540 Card Punch | `ibm_s360_2540` (`IS_PUNCH = 1`) | `0x00D` (Ch 0) | 80-column card punch output stream |
| IBM 1403-N1 Line Printer | `ibm_s360_1403` | `0x00E` (Ch 0) | EBCDIC print stream + carriage control (Space 0–3, Skip Ch 1–12) |
| IBM 1052-7 Operator Console | `ibm_s360_1052` | `0x01F` (Ch 0) | Printer-keyboard console (Write, Write+CR, Read Inquiry, Audible Alarm, Sense) |
| IBM 2400 Magnetic Tape / 2803 CU | `ibm_s360_2400` | `0x180` (Ch 1) | AWS-format magnetic tape (Write, Read, Read Backward, WTM, Rewind, BSB/BSF/FSB/FSF, Tape IPL) |
| IBM 2311 Disk Drive / 2841 CU | `ibm_s360_2311` | `0x190` (Ch 1) | CKD disk storage (Seek, Search ID + TIC, Read/Write Data, Read Home Address, Set File Mask, Disk IPL) |
| 2030 Operator Control Panel | `ibm_s360_model30` panel controller | Front Panel | `SYSTEM RESET`, `LOAD` (IPL) + `LOAD UNIT` switches, `START`, `STOP`, `DISPLAY`/`ALTER` storage, `INTERRUPT` key, live status lamps |

## 2. Clocks, Reset, and Panel Control

- **Single synchronous clock**: `clk`, synchronous active-low reset `rst_n`.
- **SYSTEM RESET (`panel_sys_reset_pulse`)**: Asserts `sys_reset` to the CPU, channel subsystem, and peripheral controllers without erasing main core storage, general/floating-point registers, or the 2540 card reader hopper (A22-6821-7 p. 125).
- **LOAD / IPL (`panel_load_pulse` + `panel_load_unit[10:0]`)**: Asserts a 2-cycle `sys_reset` to clear active device operations, then triggers `ibm_s360_cpu.ipl_req` on `panel_load_unit` (`0x00C` card reader, `0x180` 2400 tape, or `0x190` 2311 disk). `lamp_load` stays illuminated while IPL runs or if IPL fails (absent/not-ready unit, p. 123); on success the IPL PSW is loaded from `0x000000`.
- **START / STOP**:
  - Reset enters **MANUAL** state (`lamp_manual = 1`, `lamp_system = 0`) with `stop_req = 1`.
  - `panel_start_pulse` deasserts `stop_req` and enters **SYSTEM** state (`lamp_system = 1`, resuming from the stopped PSW and registers without reset, p. 125).
  - `panel_stop_pulse` asserts `stop_req` to pause execution at the next instruction boundary (returning to **MANUAL** state) without resetting registers or storage.
- **INTERRUPT key & Interval Timer**:
  - `panel_ext_int_pulse` drives `ibm_s360_cpu.ext_int_key_req` (external interruption code `0x0040`, latched even while stopped and delivered once running and unmasked, p. 82).
  - The interval timer decrements storage location `0x0050` by `0x0000_0100` every `TIMER_PERIOD` cycles while running and pulses `ext_timer_req` (code `0x0080`) on the positive-to-negative transition of bit 31 (p. 82).
- **DISPLAY / ALTER**:
  - Bounds-checked against `MEM_SIZE_BYTES` and word alignment (`panel_addr[1:0] == 2'b00`); out-of-range `DISPLAY` returns `0` and out-of-range `ALTER` is ignored without aliasing. `ALTER` is permitted only in **MANUAL** state.

## 3. Memory Map & Permanent Storage Assignments (A22-6821-7 p. 15)

| Address | Size | Function |
|---|---|---|
| `0x0000`–`0x0007` | 8 B | IPL PSW (bytes `0x02`–`0x03` receive the 11-bit IPL device address) |
| `0x0008`–`0x0017` | 16 B | IPL CCW1 and IPL CCW2 |
| `0x0018`–`0x003F` | 40 B | Old PSWs: External (`0x18`), SVC (`0x20`), Program (`0x28`), Machine Check (`0x30`), I/O (`0x38`) |
| `0x0040`–`0x0047` | 8 B | Channel Status Word (CSW) |
| `0x0048`–`0x004B` | 4 B | Channel Address Word (CAW) |
| `0x0050`–`0x0053` | 4 B | Interval Timer word |
| `0x0058`–`0x007F` | 40 B | New PSWs: External (`0x58`), SVC (`0x60`), Program (`0x68`), Machine Check (`0x70`), I/O (`0x78`) |
| `0x0080`–`0xFFFF` | ~64 KiB | Program and data core storage (2030F configuration) |

## 4. Provenance, Licensing, and Non-Goals

- **Primary reference**: IBM System/360 Principles of Operation (A22-6821-7) and IBM 2400/2803 (A22-6862); full ledger in [`design/ibm_system360/spec/sources.md`](../../../design/ibm_system360/spec/sources.md).
- **No copyrighted IBM code or OS media is committed**: all test programs in `tb/tb_ibm_s360_model30.sv` and `host/` demos are hand-assembled original programs written for this repository.
- **Explicit non-goals in this milestone**:
  - No 2030 CCROS microcode or 1.5 µs core timing claim (that belongs to `#388`).
  - No historical OS/360 or DOS/360 boot claim yet (tracked in `#429`).
