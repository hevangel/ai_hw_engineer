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
| 8, 2 | 27,100,000 | 274,561, 0 | 1 | 64 | 173,488 |
| 2, 0, 32, 8, 2 | 29,800,000 | 318,087, 0 | 1 | 64 | 208,304 |

With the processor's EADS# input cut, the run fails at the DMA write step
(code 80), so that step does detect a stale L1.

Found while writing it: with the latency timer at 32 clocks no burst to ISA
memory survives, because the 82378IB takes about 100 clocks a dword and the
82424TX then ends the burst. That is the PCI rule working; the firmware sets
240 clocks. The 82378IB ends each transaction after one dword, so no burst
ever carries two.

Since 2026-12-29 the DMA read step copies the buffer onto itself while the
transfer runs, so that the chip's write backs find the processor writing: it
passes with BOFF# low for 148 and 146 clocks and no data bus clash (27,200,000
and 30,000,000 clocks). With the processor's BOFF# input cut it fails at the DMA
read step. The BIOS self test and the cached FreeDOS boot also pass with this
change; neither runs DMA.

## FreeDOS boot

`scripts/run_dos.sh` passed on 2026-12-27: 297,000,000 clocks, 7,260,576 DRAM
accesses with no timing error, 370 disk sectors read, none written, and
"I486 DOS BOOT OK" on screen after the FreeCom banner. The chip set is at its
reset settings throughout, so no cache, burst or DMA is involved.

Two faults were found on the way, both in the testbench's new disk model, none
in the chips: it reported ready while held in soft reset, and its identify data
lacked the sector size the BIOS sizes transfers by.

## FreeDOS boot with the caches on

`CACHED=1 scripts/run_dos.sh` passed on 2026-12-27: 133,300,000 clocks against 297,000,000
with the caches off, 332,186 DRAM accesses with no timing error, 2,162,678 L2
SRAM writes, 9,154 PCI bursts held, 370 disk sectors read, and the same marker
on screen.

The first attempt did not: the VGA BIOS never started. The set-up code shared
with `fw/setup.s` flushed the uninitialised L2 with write-back selected, which
wrote random lines into DRAM. Our own firmware was wrong, not the chip; see the
[post-mortem](../../../failure_notes/2026-12-27-saturn486-l2-flush-writeback.md).
The set-up firmware now checks that memory written before the caches come on
survives, and fails with code 41 on the old value.

## What this shows, and what it does not

The processor bus, the 82424TX's routing of memory and I/O, its DRAM
controller, the PCI link to the 82378IB, that chip's BIOS decode, ISA cycles
(8 and 16 bit) and timers ran firmware and an operating system written by
others.

- The BIOS alone runs at reset settings: it programs neither bridge. It does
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
