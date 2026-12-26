# saturn_486 report

`scripts/run_sim.sh` passed on 2026-12-26 (Verilator 5.020) with the pinned
BIOS and VGA BIOS.

| Observation | Value |
|---|---|
| Debug port | VGA BIOS identification, then "No bootable device." |
| Screen | VGA BIOS notice, "Bochs 3.1.devel BIOS", "FATAL: No bootable device" |
| Clocks from reset | 163,100,000 |
| DRAM accesses, timing errors | 273,590, 0 |

No change to either chip was needed. The faults met while bringing it up were
in the testbench.

## What this shows, and what it does not

The processor bus, the 82424TX's routing of memory and I/O, its DRAM
controller, the PCI link to the 82378IB, that chip's BIOS decode, ISA cycles
and timers ran firmware written by others.

- Only reset settings: one 2 MB DRAM row, no L2 cache, no posting, no
  shadowing, no DMA. The BIOS programs neither bridge. It does write
  configuration mechanism #1 (CF8h-CFFh), which this chip set does not have,
  and finds no PCI devices.
- The processor is this repository's transaction reference model, not the
  [pipelined 486](../../../design/intel_80486dx/) and not hardware.
- The keyboard controller, CMOS clock and VGA are models with only the
  behaviour this boot needs.
- Lint with the chip waivers leaves one warning: a signal inside the reused
  386 core has the same name as the board's `sa` pins. No synthesis of the
  board was run.
- The BIOS is slow here because it is fetched over the 8-bit ISA path with no
  shadow copy and no caching.
