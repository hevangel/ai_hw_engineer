# Verification report: AMD-640 and AMD-645

## Result

`scripts/run_all.sh` and `scripts/run_bios.sh` passed on 2026-12-24.

| Step | Result |
|---|---|
| Verilator 5.020 `--lint-only -Wall` | pass (PINCONNECTEMPTY and TIMESCALEMOD waived for the reused cores in the AMD-645) |
| Formal (SymbiYosys with Yices and Yosys 0.33; ECC by Yosys 0.72 SAT) | 11 proofs and their covers pass |
| Unit simulation | 1707 checks, 0 failures |
| Both chips on one PCI bus | 345 checks, 0 failures |
| 86Box comparison | 7224 values compared (including 128 scan code translations); 120 documented differences; 0 shadow-decode mismatches |
| L1 snoop ROM on the Pentium core | `SNOOP PASS`; `SNOOP FAIL` with EADS# cut |
| Firmware boot on the Pentium core | ends at "No bootable device"; 0 DRAM protocol errors |
| Yosys 0.72 generic synthesis | no latches |

| Top | Cells |
|---|---:|
| amd640_top | 6208 |
| amd640_l2 | 516 |
| amd640_socket7 | 414 |
| amd645_top (with the four reused cores) | 22897 |
| amd645_udma_crc | 65 |
| amd640_chipset | 30673 |

Synthesis uses `-nofsm` because Yosys 0.72 hits an internal assertion in
`fsm_expand` on `amd640_top`. Yosys 0.33 cannot parse the reused MC146818.

## Firmware boot

[intel_pentium/p5](../../intel_pentium/p5/) drives the chipset through
`amd640_socket7`. It fetches the open-source Bochs legacy BIOS (Ubuntu
`bochsbios` 2.7+dfsg-4build5, SHA-256 `64811818...552c4ac`) from the ROM path
of the AMD-645, runs the LGPL VGA BIOS (`vgabios` 0.8a+ds-2) from a video card
model on the PCI bus, initialises the keyboard, takes 57 timer interrupts and
prints:

```
Bochs 2.7 BIOS - build: 08/01/21
Options: apmbios pcibios pnpbios eltorito
Press F12 for boot menu.
FATAL: No bootable device.
```

31.8 million clocks, 676,397 instructions. The timer input was run at one
pulse per 2 clocks to shorten the boot delay.

This BIOS is written for emulators with Intel 440FX chipsets, so it does not
program the AMD-640's DRAM, cache or shadow registers. It exercises the reset
path, ROM decode, DRAM at its reset configuration, the L2, legacy I/O, PCI
configuration cycles, the keyboard controller, interrupts and video memory. It
is not evidence that a VIA VP2 board BIOS would run: those are copyrighted
vendor images and none was used.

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
- The processor cache is kept write-through (WB/WT# low). No HITM# write-back
  and no NA# pipelining.
- One open DRAM page at a time.
- IDE programmed I/O carries no data, and ISA memory cycles other than ROM
  reads are absent, so nothing has booted from a disk.
- No period board BIOS has run.
- The USB engine does not budget bit times within a frame.
- Expected values and RTL come from the same author's reading of the data
  sheets. Independent evidence covers register masks, shadow decode, interrupt
  steering and scan code translation (86Box), and what the Pentium core and
  the two BIOS images exercise.
