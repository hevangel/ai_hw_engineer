# MCM/70 specification

Status: specification drafted during initial research; RTL integration and
verification follow the plans. Issue:
[hevangel/ai_hw_engineer#447](https://github.com/hevangel/ai_hw_engineer/issues/447).

The MCM/70 (Micro Computer Machines Inc., Toronto/Kingston, Canada) is a
desktop APL computer built around an Intel 8008. This system reconstructs the
whole machine in SystemVerilog on top of the repository's 8008 core and runs
the authentic MCM/APL firmware.

## Historical sources and provenance

| Fact | Value | Source | Class |
| --- | --- | --- | --- |
| Announcement | 25 September 1973, Toronto; 27 September New York, 28 September Boston | MCM/70E Emulator Guide v2.1 (Z. Stachniak, YUCoM, Dec 2019), Introduction; Stachniak, *The MCM/70 Microcomputer* | VERIFIED |
| APL prototype shown | May 1973, Fifth International APL Users' Conference, Toronto | MCM/70E Guide, Introduction | VERIFIED |
| CPU | Intel 8008 | MCM/70E Guide §1 Hardware | VERIFIED |
| ROM | "32KB" in the MCM/70E Guide; production machines are also described as 14 KB | MCM/70E Guide §1; Stachniak, *The MCM/70 Microcomputer* ("The MCM/70's 14KB of ROM") | CORROBORATED (capacity differs by revision; the image set used here is 6 KiB fixed + 32 KiB banked) |
| RAM | 2 KB, 4 KB or 8 KB | MCM/70E Guide §1; MCM/70 User's Guide (1974) (the "2K model", with 4K/8K options) | VERIFIED |
| Display | Burroughs Self-Scan model C4047, 32 characters | MCM/70E Guide §1 | VERIFIED |
| Display geometry | 222 columns x 7 rows, 5x7 dot character matrix | MCM/70 User's Guide §1.2 (5 x 7 matrix); MCM70E-derived display refresh (`refresh_SS`, 222 columns) | VERIFIED for 7 rows and 5x7 cells; 222 columns CORROBORATED |
| Cassette | up to two MFE Computer Access Systems Model 250 digital drives | MCM/70E Guide §1 | VERIFIED |
| Keyboard | 46 keys, IBM 2741 layout | MCM/70E Guide §1 | VERIFIED |
| Software | MCM/APL interpreter; EASY (External Allocation SYstem) and AVS (A Virtual System) operating-system components in ROM | MCM/70E Guide §1 Software; MCM/70 User's Guide Appendix B | VERIFIED |
| Power | no on/off switch: START turns it on, `[]OFF` turns it off; battery-backed power-fail protection | MCM/70E Guide §2 and §7; MCM/70 User's Guide ch. 21 | VERIFIED |
| Printer | MCP-132 (Diablo HyType I) in 1975 | MCM/70E Guide §6 | VERIFIED |

### Firmware and media provenance

The ROM images (`ROM6k`, `ROMs0-C`) and the tape images (`empty.tp`,
`utils.tp`, `demo.tp`) are part of the **MCM70E v2.0** package by Zbigniew
Stachniak / York University Computer Museum (YUCoM). Their license permits
use, copying and modification of the emulator software but states that
`ROM6k` and `ROMs0-C` "can be neither modified nor sold separately". They are
**not** redistributed in this repository: `scripts/fetch_media.sh` copies them
from a local MCM70E unpacked directory (or downloads the documented public
locations) into the git-ignored `media/` folder, and the testbench only runs
when they are present. The MCM/70 User's Guide is likewise not committed.

The MCM70E source is not a public reference in this repository. A GPL-2.0
public port of it, [jefflomax/blazor-canvas-mcm70-poc](https://github.com/jefflomax/blazor-canvas-mcm70-poc),
is used as a *read-only cross-check* of the hardware behaviour this system
models (memory decoding, I/O ports, keyboard matrix, display refresh and tape
status). Nothing is copied from it; each behaviour below cites it as
CORROBORATED or INFERRED, never as VERIFIED hardware documentation.

## Hardware and integration

### CPU and bus

- Intel 8008, 0.8 MHz (Wikipedia/Stachniak), reuse of
  `design/intel_mcs8/intel_8008` (`intel_8008_native` through
  `board/intel_8008_bus.sv`). No CPU change: any defect found is filed as a
  separate 8008 issue.
- 8008 I/O convention (repository 8008 spec): PCC cycle, port < 8 is an INP
  read, port >= 8 is an OUT write.
- `BOOT_STOPPED=0` on reset: the machine's START key powers the CPU and the
  firmware starts at address 0 (the MCM/70 has no STOPPED boot path in the
  emulator model).

### Memory map (14-bit address, 16 KiB)

Reconstructed from the MCM70E-derived memory model; the hardware board set
(CPU, ROM, memory, I/O boards) is documented by the YUCoM collection.

| Range | Size | Function | Class |
| --- | --- | --- | --- |
| `0000`-`17FF` | 6 KiB | fixed ROM (`ROM6k`) | CORROBORATED |
| `1800`-`1FFF` | 2 KiB | banked ROM window, 16 banks of 2 KiB selected from the 32 KiB `ROMs0-C` image | CORROBORATED |
| `2000`-`3FFF` | 8 KiB | RAM (2/4/8 KB populated; the reconstructed machine is 8 KB) | CORROBORATED |
| `2021`-`20FE` | 222 bytes | Self-Scan display refresh memory inside RAM (inverted column bytes) | CORROBORATED |

Addresses above `3FFF` are not decoded (the 8008 only produces 14 bits).

### I/O map

Port number = 8008 `io_port`. All entries are CORROBORATED by the
MCM70E-derived model unless noted.

| Port | Dir | Function |
| --- | --- | --- |
| 0 (`INP 0`) | in | Keyboard row read. A holds the column mask; the result is the row bits of the pending key (0 if none). |
| 1 (`INP 1`) | in/out | System control. A=0: power/BOUNCE status (bit 1). A=1: reset Omniport peripherals. A=2: power off / orderly shutdown. A=4: refresh display. |
| 2 (`INP 2`) | in | Status of the selected device (`OUT 9`): printer (answer-back code 66 then status 241), cassette 0/1 status byte, 0 when none. |
| 3 (`INP 3`) | in | Data byte from the selected cassette (clears receive-data-available). |
| 8 (`OUT 8`) | out | ROM bank select: bank = A[7:4], copied to `1800`-`1FFF`. |
| 9 (`OUT 9`) | out | Select I/O device: `01` printer, `C8` cassette 0, `C9` cassette 1. |
| 10 (`OUT 10`) | out | Control the selected device: printer command high byte; cassette speed/direction/write enable. |
| 11 (`OUT 11`) | out | Data to the selected device: printer command low byte, or cassette write byte. |
| 31 (`OUT 31`) | out | Display column strobe (the Self-Scan shift; no data effect in the emulator model). |
| 7 (`OUT 7`) | out | Short delay (~140 us in the original); modelled as a fixed number of clocks. |

Cassette speed/control bits (`OUT 10`): bit 4 = write head enabled, bits 2:0
= movement (`0` stop, `3` slow forward, `5` slow reverse, `0xB` fast forward,
`0xD` fast reverse; with bit 4 set, `0x13` writes while moving slowly
forward). Status byte bits: 0 data pause, 1 write
disabled, 2 cassette unloaded, 3 not ready, 4 receive overrun, 5 parity
error, 6 transmit buffer empty, 7 receive data available.

### Keyboard

The keyboard is a matrix scanned by the firmware: the CPU writes a column
mask to port 0 and reads back the row bits. Key codes are the host character
codes (APL code points) mapped to (column, row) pairs by the keyboard table in
the MCM70E-derived model. The RTL implements the same matrix so the firmware
scan is authentic; the browser sends characters, which the host translates to
matrix coordinates.

### Display

The Burroughs Self-Scan is a plasma panel: 222 columns of 7 dots driven a
column at a time. In the MCM/70 the 222 column bytes live in RAM
(`2021`-`20FE`) and are continuously refreshed by the system; during APL
execution the same bytes are reused as scratch memory, which is the famous
"garbage" on screen. The RTL exposes the column bytes as an output; the
frontend renders 222 x 7 dots. Character-cell decoding (32 characters) is a
frontend convenience only.

## Assumption ledger

| # | Assumption | Evidence | Class |
| --- | --- | --- | --- |
| A1 | The `1800`-`1FFF` window is a 2 KiB bank selected by `OUT 8` high nibble | MCM70E-derived model | CORROBORATED |
| A2 | Display memory is `2021`-`20FE`, 222 inverted column bytes | MCM70E-derived model + user's guide 5x7 matrix | CORROBORATED |
| A3 | Keyboard matrix column masks are A bits and rows are the read byte | MCM70E-derived model | CORROBORATED |
| A4 | Cassette advances one cell per 82 executed instructions while moving | MCM70E-derived model comment ("selected experimentally") | APPROXIMATED |
| A5 | `OUT 31` has no data side effect beyond the refresh | MCM70E-derived model | INFERRED |
| A6 | `OUT 7` delay is a fixed clock count, not 140 us analog timing | MCM70E-derived model | APPROXIMATED |
| A7 | The exact populated ROM capacity per machine revision | Sources disagree (14 KB vs 32 KB) | UNKNOWN |
| A8 | The character-to-column mapping of the 32-character line | Not documented in the sources read | UNKNOWN (rendered as raw dots) |

## Scope and qualification

- Reconstructed: CPU integration, memory decode, ROM banking, display
  refresh memory, keyboard matrix, cassette block model, printer port, power
  on/off model.
- Qualified: cassette timing is a functional cell model, not analog tape
  timing; the Self-Scan is rendered as a dot matrix, not plasma physics; the
  power-fail protection is modelled at the software-visible level.
- Not implemented: MCP-132 printer mechanics (port model only), Omniport
  expansion devices other than the printer.

## Acceptance criteria

1. The authentic MCM/APL firmware boots: START (`INP 1`), `MCM/APL` message,
   RETURN, and `2+2` returns `4`.
2. ROM bank switching, memory decode and display refresh memory are unit
   tested; the keyboard matrix returns the documented (column, row) pairs.
3. APL evaluation runs on the RTL: scalar and vector arithmetic, `iota`,
   reduction, scan, reshape, indexing, matrix operations, user-defined
   functions, workspace commands (`[]VA`, `[]FN`, `[]WA`).
4. Cassette operations (`[]XN` listing, `[]XR` read, `[]XW` write, `[]WC`)
   work against `utils.tp`/`empty.tp`.
5. `verilator --lint-only -Wall`, the directed tests, the firmware boot test
   and Yosys synthesis pass (formal where applicable).
6. The browser frontend drives the RTL simulation over HTTP: enclosure with
   APL keyboard, 32-character plasma display, cassette controls, START/OFF,
   workspace and tape loading, optional developer view (registers, memory,
   I/O trace, instruction trace). JavaScript only renders and forwards input.
7. `report/final_report.md` records exact commands, results and limitations.
