# AMD-640 chipset (AMD-640 + AMD-645)

AMD's two-chip Socket 7 core logic for the K6 generation:

| Chip | Function | Folder | Issue |
|---|---|---|---|
| AMD-640 system controller (northbridge) | Processor bus, L2 cache, DRAM, PCI bridge | [amd_640](amd_640/) | [#616](https://github.com/hevangel/ai_hw_engineer/issues/616) |
| AMD-645 peripheral bus controller (southbridge) | PCI-ISA bridge, legacy I/O, IDE, USB, power management | [amd_645](amd_645/) | [#617](https://github.com/hevangel/ai_hw_engineer/issues/617) |

Family issue: [#510](https://github.com/hevangel/ai_hw_engineer/issues/510).

## History and importance

When the K6 launched in 1997, AMD could not rely on Intel for Socket 7 core
logic with SDRAM, Ultra DMA/33, USB and ACPI. It offered the AMD-640 chipset
under its own name; the design was licensed from VIA and matches the Apollo
VP2 (VT82C595 north bridge with VT82C586B south bridge). The AMD-640 keeps
VIA's register layout but reports AMD-documented identifiers (1106:1595).

**First introduced: 1997.** The evidence is AMD's own documents: the BIOS
design note 21338A is dated March 1997 and data sheets 21090C and 21095B are
dated June 1997 and marked preliminary. No launch announcement with a first
shipment date was located, so the month of introduction is not claimed.
Sources and checksums: [references](references/bibliography.md).

## Documents

- [Family specification and boundary ledger](spec/spec.md)
- [AMD-640 specification](amd_640/spec/spec.md)
- [AMD-645 specification](amd_645/spec/spec.md)
- [Implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)
- [Bibliography](references/bibliography.md)

## Status

A register-level and behavioural reconstruction. Both chips share one PCI bus
in [amd640_chipset](src/amd640_chipset.sv), and
[amd640_socket7](src/amd640_socket7.sv) gives the processor side its pins. The
repository's Pentium core, with a write-back data cache, runs the open-source
Bochs legacy BIOS through the two chips and boots from an IDE disk after a
short [board initialisation routine](tb/board_init.S). No period VIA or AMD
board BIOS has been run, and nothing here is cycle or electrically accurate. Read the limits
in the [report](report/final_report.md) before reusing it.

## Running the checks

```sh
git submodule update --init external/86box/86Box
design/amd_640/scripts/run_all.sh
```

Needs Verilator, SymbiYosys with Yices, Yosys 0.72 (the version the
repository's Dockerfile pins), a C compiler and Python 3.

The boot runs are separate because they take about an hour. With the Debian
or Ubuntu packages `bochsbios` and `vgabios` installed:

```sh
design/amd_640/scripts/run_bios.sh
```
