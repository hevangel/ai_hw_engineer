# saturn_486 specification

An Intel486 board on the Intel 420TX (Saturn) chip set, built to run firmware
against the chip set designs in this repository.

## Hardware

| Part | Model | Where |
|---|---|---|
| Processor | [i486 transaction reference](../../../design/i486_reference/), its 486 pin wrapper | RTL |
| Host bridge, DRAM and cache control | [82424TX](../../../design/intel_420tx/intel_82424tx/), reconstructed without its data sheet | RTL |
| PCI to ISA bridge, arbiter, 8259, 8254, 8237 | [82378IB](../../../design/intel_420tx/intel_82378ib/) | RTL |
| DRAM (page mode), L2 SRAMs | the 82424TX testbench models | testbench |
| BIOS ROM, VGA ROM and text memory, VGA registers, CMOS clock, keyboard controller | behavioural | testbench |
| A test device on DMA channel 2 | behavioural | testbench |

One clock drives the processor, the bridge and PCI. The 82378IB sits at
IDSEL AD18 (device 2). The 82424TX's reset requests and port 92h restart the
processor. The A20 gate is the OR of the keyboard controller model's and port
92h's. The 8254 is clocked at one twenty-eighth of the system clock.

The data path unit (82423TX) is not a separate part: the 82424TX model carries
its own data.

## Firmware

Not stored here. Both images are from Bochs commit
`21643e717a713369c246095d49a422fea3c6ed80`, as the 486 reference uses them.

| Image | Path in Bochs | SHA-256 |
|---|---|---|
| System BIOS (64 KB, LGPL) | `bochs/bios/BIOS-bochs-legacy` | `ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62` |
| VGA BIOS (32 KB, LGPL) | `bochs/bios/VGABIOS-lgpl/VGABIOS-lgpl-latest.bin` | `157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37` |

## Set-up firmware

[`fw/setup.s`](../fw/setup.s) is a 64 KB ROM of our own that runs from reset in
place of a BIOS. In order it: finds the two bridges with configuration
mechanism #2; sizes the five DRAM rows; shadows its own segment into DRAM;
enables the write-back L2 cache, the L1, all posting and PCI bursts, and
MEMCS#; tests memory; writes a burst to the VGA window; counts timer
interrupts; runs DMA into a cached buffer and back out of dirty lines; then
flushes, turns the L2 off and reads again. It reports on port 402h and halts.

The DMA test device: a write to port E0h raises DREQ2; it supplies bytes
i ^ 5Ch for a transfer to memory and sums bytes taken from memory, readable at
E1h.

## Boot stub

The Bochs BIOS programs neither bridge. [`fw/stub.s`](../fw/stub.s) does it
first: `scripts/patch_bios.py` puts it into unused space of the pinned image
at F000:A400h and points the reset vector at it. It sizes DRAM, shadows the
system BIOS and the VGA BIOS (C0000h-C7FFFh), turns on the caches, posting and
MEMCS#, and jumps to the BIOS's own entry. After a processor reset with the chip
set still configured it only turns the L1 back on. The sizing and enabling code
is shared with the set-up firmware ([`fw/chip.inc`](../fw/chip.inc)).

## Disk

An ATA master at 1F0h-1F7h and 3F6h on the ISA bus, in the testbench: PIO
identify, read and write of the image held in memory, IRQ14, and IOCS16# on
the data port so the 82378IB moves words in one cycle. With a disk, CMOS tells
the BIOS to boot from it. The DOS run uses the FreeDOS 1.4 LiteUSB image and
the startup files that the [486 reference](../../../design/i486_reference/)
prepares.

## Acceptance

The self test runs from the reset vector to the boot attempt: the VGA BIOS is
installed, the system BIOS banner is in text memory, the debug port reports
"No bootable device", and the DRAM model saw no timing violation; with the boot stub also more than 100,000 L2 SRAM writes, so the
caches were in use.

The set-up firmware reports "SETUP PASS" and the right DRAM size for two row
populations, and the testbench itself sees PCI bursts, processor
invalidations, L2 SRAM writes and the DMA bytes.

FreeDOS prints "I486 DOS BOOT OK" from its startup file, with no DRAM timing
violation.

## Not modelled

A floppy drive, a real IDE timing, interrupts from ISA devices other than the
timer and the disk, a real VGA, SMM. The Bochs BIOS has no PCI support and programs neither bridge,
so under it the chip set keeps its reset settings. There is no web interface.
