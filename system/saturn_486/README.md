# saturn_486

An Intel486 board on Intel's first PCI chip set, the 420TX (Saturn): the
repository's 486 reference model, [82424TX](../../design/intel_420tx/intel_82424tx/)
and [82378IB](../../design/intel_420tx/intel_82378ib/) on one PCI bus, booting
a PC BIOS in RTL simulation. It is a test board, not a copy of a product.

Intel unveiled the chip set in November 1992
([Microprocessor Report](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/061602.pdf),
December 1992). It was the processor side and ISA bridge of early PCI 486
systems.

## Web interface and waveform

No screenshot is available: this system has no web interface or waveform
capture yet.

## Run

Get the two Bochs images listed in the [specification](spec/spec.md#firmware),
then, from this folder, with Verilator and a C++ toolchain:

```sh
BIOS_ROM=/path/to/BIOS-bochs-legacy VGA_ROM=/path/to/VGABIOS-lgpl-latest.bin sh scripts/run_sim.sh
```

The set-up firmware needs no download, only GNU binutils:

```sh
sh scripts/run_setup.sh
```

To boot FreeDOS from an ATA disk, give the same ROMs and the pinned FreeDOS
1.4 LiteUSB image (`FD14LITE.img`, inside
[FD14-LiteUSB.zip](https://download.freedos.org/1.4/FD14-LiteUSB.zip)):

```sh
BIOS_ROM=... VGA_ROM=... DOS_DISK=/path/to/FD14LITE.img sh scripts/run_dos.sh
```

The first two take several minutes, the DOS boot longer. Add `CACHED=1` to the
DOS boot to have a [boot stub](fw/stub.s) configure the chip set first. `+trace` prints POST codes and progress,
`+history` the instructions before the processor first leaves the ROM.

## Verification and boundaries

The BIOS self test completes, with the chip set at its reset settings. Our own
[set-up firmware](fw/setup.s) configures it and passes its checks with caches,
posting and DMA on. FreeDOS 1.4 boots to its shell from an ATA disk, both with
the chip set at its reset settings and, through the boot stub, with the caches
and posting on. See the [report](report/final_report.md).

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
