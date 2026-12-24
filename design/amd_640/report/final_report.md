# Verification report: AMD-640 and AMD-645

## Result

`scripts/run_all.sh` and `scripts/run_bios.sh` passed on 2026-12-24 (the disk
boot was rerun alone after a fix to the bench's stop condition).

| Step | Result |
|---|---|
| Verilator 5.020 `--lint-only -Wall` | pass (PINCONNECTEMPTY and TIMESCALEMOD waived for the reused cores in the AMD-645) |
| Formal (SymbiYosys with Yices and Yosys 0.33; ECC by Yosys 0.72 SAT) | 11 proofs and their covers pass |
| Unit simulation | 1707 checks, 0 failures |
| Both chips on one PCI bus | 382 checks, 0 failures |
| 86Box comparison | 7224 values compared (including 128 scan code translations); 120 documented differences; 0 shadow-decode mismatches |
| L1 snoop ROM on the Pentium core | `SNOOP PASS` with both directions of dirty-line transfer (below) |
| Firmware boot on the Pentium core | alone to "No bootable device"; with board init, a disk boot; 0 DRAM protocol errors |
| Yosys 0.72 generic synthesis | no latches |

| Top | Cells |
|---|---:|
| amd640_top | 6222 |
| amd640_l2 | 516 |
| amd640_socket7 | 428 |
| amd645_top (with the four reused cores) | 23073 |
| amd645_udma_crc | 65 |
| amd640_chipset | 31027 |

Synthesis uses `-nofsm` because Yosys 0.72 hits an internal assertion in
`fsm_expand` on `amd640_top`. Yosys 0.33 cannot parse the reused MC146818.

## Firmware boot

[intel_pentium/p5](../../intel_pentium/p5/) drives the chipset through
`amd640_socket7`. It fetches the open-source Bochs legacy BIOS (Ubuntu
`bochsbios` 2.7+dfsg-4build5, SHA-256 `64811818...552c4ac`) from the ROM path
of the AMD-645 and runs the LGPL VGA BIOS (`vgabios` 0.8a+ds-2) from a video
card model on the PCI bus. `scripts/run_bios.sh` makes three runs.

| Run | Result | Clocks |
|---|---|---|
| `tb/snoop_test.S` | ISA DMA writes into a modified L1 line and reads data held only in the L1; both lines are written back first | 12,801 |
| BIOS alone, chipset at reset defaults | Keyboard initialised, 57 timer interrupts, `FATAL: No bootable device.` | 31.8 million |
| `tb/board_init.S`, then the BIOS, with a disk | `ata0 master: SIMULATED DISK`, `Booting from Hard Disk...`, `DISK BOOT PASS`; 17 sectors read, 8 written | 13.3 million |

The timer input was run at one pulse per 2 clocks to shorten the boot delay.

`board_init.S` is this repository's own code, placed in an unused area of the
BIOS image with the reset vector pointed at it. It does a board boot block's
job: DRAM bank ending address, 256 KB write-back L2, BIOS shadow copy and
write protection (63h), the primary IDE channel, CMOS memory size and boot
order, and the processor caches. The boot disk (`tb/boot_disk.S`) loads eight
sectors through INT 13h, checks them, writes them elsewhere and compares a
read-back.

The disk, `tb/ata_disk.h`, is a PIO-only model written for this test. Bringing
it up against the BIOS found two errors in the model, not in the chips:
IDENTIFY word 5 (the sector size the BIOS uses) was zero, and task-file writes
were dropped while the absent second drive was selected.

The Bochs BIOS is written for emulators with Intel 440FX chipsets, and the
initialisation above is not a board vendor's. Neither run is evidence that a
VIA VP2 board BIOS would work: those are copyrighted vendor images and none
was used.

## Defects the checks found during development

- The DRAM controller started a second refresh in the clock after `ref_done`.
- The AMD-645 function 3 programmable class code used offsets 63h-65h instead
  of 61h-63h.
- The software SMI command port was on the wrong byte lane.
- PCI configuration writes through the AMD-645 pins used the previous data.
- PIRQ steering fields followed the AMD bit diagrams, which are wrong; found
  through the 86Box comparison and confirmed by the VT82C586B data sheet.

## Differences from 86Box

All 120 are listed with reasons in
[expected_diffs.txt](../oracle/expected_diffs.txt). 86Box models VIA parts
and is evidence of VIA behaviour, not of the AMD documents.

## Limits

- Not cycle, timing or electrically accurate. The serial USB wire, analogue
  Ultra DMA timing and ISA bus timing are not modelled.
- No NA# pipelining. Every PCI master access to cacheable DRAM runs its own
  inquire cycle, one per doubleword.
- One open DRAM page at a time.
- IDE programmed I/O uses one fixed strobe length (function 1 4Ch is not
  applied); no ATAPI; ISA memory cycles other than ROM reads are absent.
- No period board BIOS has run.
- The USB engine does not budget bit times within a frame.
- Expected values and RTL come from the same author's reading of the data
  sheets. Independent evidence covers register masks, shadow decode, interrupt
  steering and scan code translation (86Box), and what the Pentium core and
  the BIOS images and boot code exercise.
