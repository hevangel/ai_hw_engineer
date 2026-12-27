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

## Set-up firmware

`scripts/run_setup.sh` passed on 2026-12-27.

| Rows populated (MB) | Clocks | DRAM accesses, errors | PCI bursts held | Invalidations | L2 SRAM writes |
|---|---|---|---|---|---|
| 8, 2 | 24,200,000 | 194,044, 0 | 2 | 64 | 91,564 |
| 2, 0, 32, 8, 2 | 27,000,000 | 242,210, 0 | 2 | 64 | 126,380 |

With the processor's EADS# input cut, the run fails at the DMA write step
(code 80), so that step does detect a stale L1.

Found while writing it: with the latency timer at 32 clocks no burst to ISA
memory survives, because the 82378IB takes about 100 clocks a dword and the
82424TX then ends the burst. That is the PCI rule working; the firmware sets
240 clocks. The 82378IB ends each transaction after one dword, so no burst
ever carries two.

## FreeDOS boot

`scripts/run_dos.sh` passed on 2026-12-27: 297,000,000 clocks, 7,260,576 DRAM
accesses with no timing error, 370 disk sectors read, none written, and
"I486 DOS BOOT OK" on screen after the FreeCom banner. The chip set is at its
reset settings throughout, so no cache, burst or DMA is involved.

Two faults were found on the way, both in the testbench's new disk model, none
in the chips: it reported ready while held in soft reset, and its identify data
lacked the sector size the BIOS sizes transfers by.

## What this shows, and what it does not

The processor bus, the 82424TX's routing of memory and I/O, its DRAM
controller, the PCI link to the 82378IB, that chip's BIOS decode, ISA cycles
(8 and 16 bit) and timers ran firmware and an operating system written by
others.

- Under the BIOS, only reset settings: the BIOS programs neither bridge. It does
  write configuration mechanism #1 (CF8h-CFFh), which this chip set does not have,
  and finds no PCI devices.
- The set-up firmware was written here, from the same specifications as the
  chips, several of whose registers are reconstructed. It shows the parts work
  together, not that they match Intel's.
- The processor is this repository's transaction reference model, not the
  [pipelined 486](../../../design/intel_80486dx/) and not hardware.
- The disk, keyboard controller, CMOS clock and VGA are models with only the
  behaviour these boots need. The BIOS polls the disk, so IRQ14 is wired but
  not exercised.
- Lint with the chip waivers leaves one warning: a signal inside the reused
  386 core has the same name as the board's `sa` pins. No synthesis of the
  board was run.
- The BIOS is slow here because it is fetched over the 8-bit ISA path with no
  shadow copy and no caching.
