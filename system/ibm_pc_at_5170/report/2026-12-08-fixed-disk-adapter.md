# M5: Fixed-disk adapter (`1F0h`–`1F7h`, `3F6h`–`3F7h`, `IRQ 14`, `-I/O CS16`) — 2026-12-08

## Result

The IBM PC AT 5170 system now includes the fixed-disk half of the IBM Fixed Disk
and Diskette Drive Adapter (`src/at_fixed_disk.sv`), 16-bit I/O bus support
(`-I/O CS16` on `src/ibm_pc_at_5170.sv` and `src/at_io_channel.sv`), `IRQ 14`
on slave 8259A IR6 (`INT 76h`), and a two-drive decoded-sector host media backend
(`tb/at_fixed_disk_media.hpp`).

The unchanged IBM AT REV1 BIOS passes all fixed-disk POST diagnostics (`DISK_SETUP`),
boots from drive `C:` via `INT 13h`, and boots unchanged IBM PC DOS 3.00 standalone
from `C:` after running `FDISK` (`16`-cylinder primary DOS partition) and
`FORMAT C: /S` against a Type 2 (`615/4/17`, 20 MiB) fixed-disk image. All existing
no-HD diskette regressions continue to pass with `AT37` idle compatibility.

In addition, debugging Microsoft OS/2 1.00 boot uncovered and fixed a slave-PIC
cascade `CAS0–CAS2` timing bug in [`design/intel_8259/src/intel_8259.sv`](../../../design/intel_8259/src/intel_8259.sv)
(see [`failure_notes/2026-12-08-intel8259-cascade-cas-timing.md`](../../../failure_notes/2026-12-08-intel8259-cascade-cas-timing.md)),
which also directly enables slave-PIC `IRQ 14` (`INT 76h`) for the fixed-disk adapter.

| Check | Command | Observed Result |
|---|---|---|
| Fixed-disk controller unit test | `sh system/ibm_pc_at_5170/scripts/run_fixed_disk_unit.sh` | Pass (`PASS at_fixed_disk unit tests (AT37 idle, WD1003 commands, 16-bit PIO, IRQ 14, HS3)`) |
| AT BIOS POST + `C:` boot + write-back | `sh system/ibm_pc_at_5170/scripts/run_hd_boot.sh /work/system/ibm_pc_at_5170/work/software/atbios.bin` | Pass (9m41s): `175,735,766` clocks, `11,945,665` instructions, `stopped: halt at=0000:7F10`, screen `AT HD BOOT TEST / HD PARAM OK / HD READ OK / HD WRITE OK / HD VERIFY OK / HD PASS`, `irq14=13, reads=7, writes=1`, LBA 69 write-back verified |
| PC DOS 3.00 `FDISK` + `FORMAT C: /S` + standalone `C:` boot | `sh system/ibm_pc_at_5170/scripts/run_dos_hd_boot.sh /work/system/ibm_pc_at_5170/work/software/atbios.bin` | Pass: Phase 1 (`695,000,000` clocks, `46,131,457` instructions, `1,971 s`) partitioned `C:` (`MBR slot 4`, `boot=0x80`, `type=0x01`, `start_lba=17`, `sectors=1071`), formatted with `FORMAT C: /S`, and wrote `TESTHD.TXT`; Phase 2 (`280,000,000` clocks, `18,310,409` instructions, `775 s`, no floppy) cold-booted `C:` (`diskette.mediaReads=0`, `irq14=203`, `reads=197`), screen showed `Version 3.00`, `C>dir`, `TESTHD   TXT`, `AT HD OK` |
| No-HD diskette boot regression (AT37) | `sh system/ibm_pc_at_5170/scripts/run_host_boot.sh /work/system/ibm_pc_at_5170/work/software/atbios.bin` | Pass (`1,173 s` wall): `423,466,672` clocks, `27,788,811` instructions, `stopped: halt at=0000:7EEC`, screen `AT DISKETTE BOOT TEST / READ OK / WRITE OK / PASS`, LBA 2399 verified |
| Intel 8259A flow | `sh design/intel_8259/scripts/run_all.sh` | Pass (`18 s`): Verilator lint, Verible lint, `xezim` regression (including two-chip master+slave cascade test), SymbiYosys `bmc`/`prove`/`cover`, Yosys synth (`1,046` cells) |
| Verilator RTL lint (`-Wall`) | `verilator --lint-only -Wall -Wno-SYNCASYNCNET --timescale-override 1ns/1ps` on all 5 tops | Pass (0 warnings/errors): `at_fixed_disk`, `ibm_pc_at_5170`, `ibm_pc_at_5170_ega`, `ibm_pc_at_5170_vga`, `ibm_pc_at_5170_vga_host` |
| Yosys synthesis | `sh system/ibm_pc_at_5170/scripts/run_synth.sh` | Pass: `ibm_pc_at_5170` `91,214` cells, `at_diskette_adapter` `6,759`, `at_fixed_disk` `24,967`, `ibm_pc_at_5170_ega` `130,601`, `ibm_pc_at_5170_vga` `167,177`; `check -assert` clean; only `refresh_arbiter.hold_latched` inferred |

## What was built

- **16-bit I/O channel path (`-I/O CS16`):**
  - `src/ibm_pc_at_5170.sv` gained `input logic io_cs16_n_i = 1'b1`. When low on
    an aligned word I/O access (`cpu_io_req && !bhe_n_o && !cpu_address[0]`),
    `word_io` stays low so the board does not split the cycle into two 8-bit transfers.
  - `src/at_io_channel.sv` gained `io_cs16_n_i`, `sd16_o`, `sd16_i`, and `sd16_oe_i`,
    driving `io16 = io_req && !io_cs16_n_i && !bhe_n_i && !io_port_i[0]` and
    capturing/driving all 16 bits in one bus cycle.
- **WD1003-compatible fixed-disk controller (`src/at_fixed_disk.sv`):**
  - Decodes `1F0h` (16-bit/8-bit data port), `1F1h–1F7h` (task file), `3F6h`
    (write-only fixed-disk control: bit 3 `HS3`, bit 2 `SRST`, bit 1 `nIEN`),
    and drives `hd_dir_o[6:0]` for `3F7h[6:0]` via `src/at_diskette_adapter.sv`.
  - Implements commands `1xh` Restore, `20h`/`21h` Read Sectors, `30h`/`31h` Write
    Sectors, `40h`/`41h` Read Verify, `50h` Format Track, `7xh` Seek, `90h` Execute
    Drive Diagnostics, `91h` Initialize Drive Parameters, `E4h`/`E8h` Read/Write
    Sector Buffer, and `ABRT` on unsupported commands.
  - Preserves `AT37` idle register behavior whenever `hd_present_i == 2'b00`.
- **System and host integration:**
  - `src/at_system_unit.sv` instantiates `at_fixed_disk`, drives `hd_cs16_n` from
    `!(!hlda_o && io_cycle_o && address_o[9:0] == 10'h1f0)` (avoiding any
    combinational loop through `word_io`), wires `chan_irq[14] = hd_irq14`,
    and muxes `sd16` / `hd_dir` / default-zero `hd_*` media signals.
  - `src/ibm_pc_at_5170_vga.sv` and `host/ibm_pc_at_5170_vga_host.sv` expose the
    fixed-disk media ports and `hd_irq14_o` tap; `src/ibm_pc_at_5170_ega.sv` leaves
    them tied to defaults (`AT37` idle).
  - `tb/at_fixed_disk_media.hpp`, `host/simulator.cpp`, `host/server.py`,
    `scripts/run_web.sh`, and `scripts/run_batch.sh` add two-drive image mounting
    (`--hda/--hdb`, IBM AT BIOS types 1–14 via `--hdX-type`, custom `--hdX-chs`,
    `--hdX-ro`, `--write-back`) and `"fixedDisk"` telemetry in `/api/state` and
    `status.json`.
  - Added CMOS setup images `tb/cmos_vga_hd2.hex` (640 KB + Type 2 `C:`) and
    `tb/cmos_vga_2mb_hd2.hex` (2,048 KB + Type 2 `C:`).

## Findings

1. **`-I/O CS16` loop avoidance:** Decoding `hd_cs16_n` from `io_port_o` or `sa_o`
   creates a combinational loop (`address -> io_cs16_n -> word_io -> io_port_o`),
   which Verilator flags as `UNOPTFLAT`. Decoding from raw CPU `address_o` while
   `!hlda_o && io_cycle_o` breaks the loop cleanly.
2. **AT REV1 BIOS `DISK_SETUP` and `INT 76h`:** The AT BIOS unmasks slave IRQ 14
   and master IRQ 2, runs `0x90`, `0x91`, `0x10`, `0x08`, and `0x40`, and `INT 76h`
   leaves `1F7h` unacknowledged until the main `INT 13h` routine reads `1F7h` after
   `EOI` returns — exercising edge-triggered `IRQ 14` through the fixed 8259A cascade.
3. **PC DOS 3.00 `FDISK` MBR placement:** IBM PC DOS 3.00 `FDISK` writes the first
   created primary DOS partition into slot 4 (byte offset `494`) of the MBR partition
   table (`0x80`, type `0x01` FAT12, `start_lba=17`, `sectors=1071` for a 16-cylinder
   partition), rather than slot 1.

## Known limits

- Decoded 512-byte sectors only (`AT3`, `AT40`); ECC long-mode transfers (`22h`/`23h`/`32h`/`33h`)
  and bad-track remapping are not modeled.
- Fixed uniform `CMD_DELAY_CLKS` timing (`AT41`) rather than rotational/seek mechanical timing.
- PC DOS 3.00 `run_dos_hd_boot.sh` checks MBR/filesystem artifacts, host counters, and
  VGA screen output rather than replaying a whole-run Unicorn instruction trace.
