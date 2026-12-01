# IBM System/360 — M14 Pluggable Peripheral Controllers & Channel Device Multiplexer

- Date: 2026-12-01
- Milestone: M14 (Channel Device Multiplexer + IBM 1052 Console, 2540 Card Reader/Punch, 1403 Line Printer, and 2311 CKD Disk / 2841 Control Unit + End-to-End Standalone Disk IPL)
- Owning issues: [ai_engineer#379](https://github.com/hevangel/ai_engineer/issues/379), [ai_engineer#404](https://github.com/hevangel/ai_engineer/issues/404), [ai_engineer#405](https://github.com/hevangel/ai_engineer/issues/405), [ai_engineer#406](https://github.com/hevangel/ai_engineer/issues/406), [ai_engineer#408](https://github.com/hevangel/ai_engineer/issues/408)
- Primary references: IBM System/360 Principles of Operation (A22-6821-7, pp. 75–107), IBM 2841 Storage Control / 2311 Disk Storage Drive CKD command set, and cross-checked against `luiscunhacsc/s360-model30-v01` (`src/core.js` and `src/dasd.js`, see [spec/sources.md](../spec/sources.md))

## 1. Summary of changes

M14 adds a synthesizable N-device channel multiplexer and four pluggable IBM System/360 peripheral controllers connecting directly to the M13 channel device adapter bus on `ibm_s360_cpu.sv` (with zero changes to `ibm_s360_cpu.sv` or `ibm_s360_channel.sv`).

### RTL (`src/periph/`)
- [`src/periph/ibm_s360_dev_mux.sv`](../src/periph/ibm_s360_dev_mux.sv): parameterized `N_DEVS`-slot channel bus multiplexer that decodes `io_dev_addr`, computes `io_chan_present[6:0]` and `io_dev_present`, fans out one-hot `dev_cmd_valid`/`dev_wr_valid`/`dev_rd_req`/`dev_halt_req`, and latches the active device index across a command so `io_dev_done` and `io_dev_status` route back unambiguously.
- [`src/periph/ibm_s360_1052.sv`](../src/periph/ibm_s360_1052.sv): IBM 1052 Printer-Keyboard Operator Console (unit `0x01F`, `#404`):
  - Supports Write (`0x01`), Write with Auto Carrier Return (`0x09`), Read Inquiry (`0x0A`), Audible Alarm (`0x0B`), No-Op (`0x03`), and Sense (`0x04`).
  - Internal 128-byte operator keyboard input line buffer (`rx_push`/`rx_commit`), EBCDIC TX output stream (`tx_valid`/`tx_data`/`tx_cr`), and `alarm_pulse`; invalid commands raise Unit Check (`US_UC`) with Sense byte `0x80` (Command Reject).
- [`src/periph/ibm_s360_2540.sv`](../src/periph/ibm_s360_2540.sv): IBM 2540 Card Reader/Punch (unit `0x00C` / `0x00D`, `#405`):
  - Supports 80-column card Read (`0x02`, `0x42`, `0x82`), Read Feed (`0xC2`), Punch (`0x01`, `0x41`, `0x81`), Control/Feed (`0x03`, `0x23`, `0x43`, `0x63`, `0x83`), and Sense (`0x04`).
  - Returns Unit Exception (`US_UE`) on empty hopper with `eof_key` armed, or Unit Check (`US_UC`) with Sense `0x40` (Intervention Required) when not ready.
- [`src/periph/ibm_s360_1403.sv`](../src/periph/ibm_s360_1403.sv): IBM 1403 Line Printer (unit `0x00E`, `#406`):
  - Supports Write without Space (`0x01`), Write and Space 1/2/3 (`0x09`/`0x11`/`0x19`), Write and Skip to Channel 1–12 (`0x89`..`0xE1`), Immediate Space 1/2/3 (`0x0B`/`0x13`/`0x1B`), Immediate Skip to Channel 1–12 (`0x8B`..`0xE3`), No-Op (`0x03`), and Sense (`0x04`).
  - Exposes EBCDIC print byte stream (`prt_valid`/`prt_data`) and carriage-control events (`prt_eol`, `prt_space`, `prt_skip_ch`, `prt_form_feed`).
- [`src/periph/ibm_s360_2311.sv`](../src/periph/ibm_s360_2311.sv): IBM 2311 Disk Storage Drive / 2841 CKD Control Unit (unit `0x190`, `#408`):
  - External byte-addressed CKD backing-store interface (`img_addr`/`img_we`/`img_wdata`/`img_rdata`) with parameterized geometry (`NUM_CYLS`, `NUM_HEADS`, `TRACK_BYTES`).
  - Implements `Seek` (`0x07`), `Seek Cylinder` (`0x0B`), `Seek Head` (`0x1B`), `Set File Mask` (`0x1F`), `Recalibrate` (`0x13`), `No-Op` (`0x03`), `Search ID Equal/High/Equal-or-High` (`0x31`/`0x51`/`0x71`, returning `CE|DE|SM` on match to break the standard `Search ID` + `TIC` loop), `Read Home Address` (`0x1A`), `Read Count` (`0x12`), `Read Data` (`0x06`), `Write Data` (`0x05`, enforcing file-mask write-inhibit), `Read IPL` (`0x02`, resetting to Cyl 0 Head 0 R1 for standalone Disk IPL), and 6-byte `Sense` (`0x04`).

### Verification & Tooling
- [`tb/tb_ibm_s360_periph.sv`](../tb/tb_ibm_s360_periph.sv): integrated CPU + Channel + `ibm_s360_dev_mux` + all four peripheral controllers (`0x00C`, `0x00E`, `0x01F`, `0x190`), 5 end-to-end tests (25 checks):
  - Test 1: 1052 console Write+CR (`0x09`), Alarm (`0x0B`), Read Inquiry (`0x0A`), invalid command -> `US_UC` + Sense (`0x80`).
  - Test 2: 2540 card reader 80-byte card read (`0x02`) + EOF Unit Exception (`US_UE`, CSW `0x0D400050`).
  - Test 3: 1403 line printer Write & Space 2 (`0x11`) command-chained to Skip to Channel 1 (`0x8B`).
  - Test 4: 2311 DASD Seek (`0x07`) + Search ID Equal (`0x31`) + `TIC` loop + Read Data (`0x06`), Write Data (`0x05`), Set File Mask (`0x1F`) write-inhibit + 6-byte Sense (`0x02`).
  - Test 5: End-to-end Standalone Disk IPL from 2311 (`0x190`) booting a S/360 program from Cyl 0 Head 0 R1/R2 that prints `"IPL!"` to the 1403 line printer (`0x00E`).
- [`formal/ibm_s360_periph_props.sv`](../formal/ibm_s360_periph_props.sv) & [`formal/ibm_s360_periph.sby`](../formal/ibm_s360_periph.sby): SymbiYosys BMC (depth 10) and cover (depth 10) job verifying `ibm_s360_dev_mux` address decode, `io_chan_present`, one-hot command routing, and 1052/1403 control/status reachability.
- Updated [`scripts/run_lint.sh`](../scripts/run_lint.sh), [`scripts/run_sim.sh`](../scripts/run_sim.sh), [`scripts/run_synth.sh`](../scripts/run_synth.sh), and [`scripts/run_formal.sh`](../scripts/run_formal.sh).

## 2. Measured verification results

All tool runs executed in `ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.69, SymbiYosys + Yices) from the M14 worktree.

| Gate | Command | Result |
|---|---|---|
| RTL & TB lint | `sh design/ibm_system360/scripts/run_lint.sh` | **PASS** — 0 warnings on CPU, all 5 peripheral RTL modules, and both testbenches (`Verilator -Wall`) |
| Directed simulation | `sh design/ibm_system360/scripts/run_sim.sh` | **PASS** — `IBM S360 M13 CORE TESTS PASSED (470 checks)` + `IBM S360 M14 PERIPHERAL TESTS PASSED (25 checks)` |
| Synthesis (Yosys) | `sh design/ibm_system360/scripts/run_synth.sh` | **PASS** — `Found and reported 0 problems`, `no latches inferred`; `ibm_s360_dev_mux`: 81 cells, `ibm_s360_1052`: 140 cells, `ibm_s360_2540`: 128 cells, `ibm_s360_1403`: 128 cells, `ibm_s360_2311`: 471 cells (CPU hierarchy unchanged) |
| Formal: `ibm_s360_periph` | `sby -f ibm_s360_periph.sby bmc` / `cover` | **PASS** — depth 10 BMC + all 4 cover statements reached in step 3 (1 s, Yices) |

## 3. Remaining scope and limitations

- Variable-length write commands (`1052`, `1403`, `2540` punch, `2311` Write Data) detect end-of-transfer via a 5-cycle `!dev_wr_valid` idle timeout so no channel-interface changes are required; data-chaining gaps on `ibm_s360_channel` are 2 cycles (4 cycles with `TIC`), safely below the timeout.
- `ibm_s360_2311` implements the core CKD read/write/search/IPL path; full multi-track overflow, `Search Key`, `Write Count Key Data` (`0x1D`) formatting, and `2314` geometry belong to follow-up work when booting DOS/360 or OS/360.
- IBM 2400 magnetic tape (`#407`), Model 30 system integration (`#393`), IBM diagnostics (`#441`), and historical OS boot (`#429`) remain next milestones.
