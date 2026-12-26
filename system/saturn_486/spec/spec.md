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

## Acceptance

The self test runs from the reset vector to the boot attempt: the VGA BIOS is
installed, the system BIOS banner is in text memory, the debug port reports
"No bootable device", and the DRAM model saw no timing violation.

## Not modelled

A disk, a floppy drive, interrupts from ISA devices, a real VGA, L1 snooping by
DMA (no DMA is started). This BIOS has no PCI support and programs nothing in
either bridge, so the chip set runs with its reset settings: one DRAM row of
2 MB, no L2 cache, no posting, no shadowing. There is no web interface.
