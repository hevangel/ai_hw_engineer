# Cyrix Cx486 family

Cyrix's first x86 processors offered the 486 instruction set to 386 system
designs (Cx486SLC and Cx486DLC, 1992) and then to the 486 socket (Cx486DX,
1993). Tracked by
[issue #382](https://github.com/hevangel/ai_hw_engineer/issues/382).

## Member ledger

| Member | Issue | Socket and bus | On-chip cache | FPU | Date evidence | Model |
| --- | --- | --- | --- | --- | --- | --- |
| [Cx486SLC](cyrix_cx486slc/) | [#408](https://github.com/hevangel/ai_hw_engineer/issues/408) | 386SX-compatible, 16-bit data, 24-bit address | 1 KB, direct or 2-way, write-through | External | 1992* (February 1992 data sheet) | [src](cyrix_cx486slc/src/) |
| [Cx486DLC](cyrix_cx486dlc/) | [#409](https://github.com/hevangel/ai_hw_engineer/issues/409) | 386DX-compatible, 32-bit data and address | 1 KB, direct or 2-way, write-through | External | 1992* (May 1992 data sheet) | [src](cyrix_cx486dlc/src/) |
| [Cx486DX](cyrix_cx486dx/) | [#410](https://github.com/hevangel/ai_hw_engineer/issues/410) | 486DX-style | 8 KB, write-back capable on silicon | Integrated | 1993* (sampling by August 1993) | [src](cyrix_cx486dx/src/) |

`*` marks the earliest located dated evidence, not a confirmed first shipment.

## Naming and variant boundaries

- The three names are Cyrix part names, confirmed by the data sheets and the
  [Cyrix CPU detection guide](https://www.ardent-tool.com/CPU/docs/Cyrix/detect.pdf). That guide gives device identifiers 00h (SLC), 01h (DLC), 1Ah
  (DX) and 1Bh (DX2).
- Out of scope: Cx486DX2, DX4, SLC2, SLC/e, DRx2, Cx486S and the TI and
  SGS-Thomson licensed parts. TI and ST documents are used as secondary
  sources where the Cyrix document was not located, and are labelled so.
- Package, speed grade and voltage versions are not separate models. The DX
  electrical data lists 3.3 V and 5 V parts at several speeds; RTL does not
  express either.

## Design approach

The members reuse the repository's verified integer cores and add only the
Cyrix-specific parts:

- SLC and DLC: the shared 386/486 core in its 486 instruction profile, the 386
  prefetch queue and bus units, and new Cyrix configuration registers, 1 KB
  cache and front end in [common/src](common/src/).
- DX: the [486 reference](../i486_reference/) with its x87 and 8 KB cache,
  plus the Cyrix configuration ports.

This reproduces programmer-visible behaviour from documentation. It is not
Cyrix's microarchitecture, and no cycle, electrical or silicon equivalence is
claimed.

## Reproducing the checks

```bash
export LINUX12_BOOT_DISK=/path/to/slackware-3.0/bare
export LINUX12_ROOT_DISK=/path/to/slackware-3.0/color.gz
bash design/cyrix_cx486/common/scripts/run_all.sh
```

Results were produced with Verilator 5.054, Yosys 0.33 (`CYRIX_YOSYS` selects
another binary) and GNU binutils. The device-top synthesis step needs Yosys
0.69 or newer and is reported as skipped with older versions; it treats the
shared CPU cores as black boxes.

The script runs lint, directed and random simulation, the Linux 1.2.13 boot on
all three models, bounded formal checks and module synthesis. The media are the
[Slackware 3.0](https://www.ibiblio.org/pub/historic-linux/distributions/slackware-3.0/)
`bootdsks.144/bare` and `rootdsks/color.gz` images; they are not redistributed.

## Sources

- [Cx486DLC data sheet, order 94076-01, May 1992](https://www.dosdays.co.uk/media/cyrix/Cyrix_Cx486DLC_Data_Sheet_May92.pdf)
- [Cx486SLC data sheet, February 1992](https://bitsavers.mirrorservice.org/components/cyrix/Cyrix_Cx486SLC_Data_Sheet_Feb92.pdf)
- [Cyrix CPU detection guide](https://www.ardent-tool.com/CPU/docs/Cyrix/detect.pdf)
- [TI486 SM-mode reference guide SRZU019A](http://www.ardent-tool.com/CPU/docs/TI/486dx2sm.pdf) (secondary source for the DX configuration registers)
- [Cyrix Cx486DX/DX2 data sheet, electrical chapter only](https://datasheet.octopart.com/CX486DX2-V66QP-Cyrix-datasheet-180483413.pdf)
- [ST486DX/DX2 preliminary data](https://datasheets.chipdb.org/SGS%20Thomson/486/2475.PDF) (licensed part, secondary)
- [Microprocessor Report, 23 August 1993](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/071101.pdf)

The complete Cyrix Cx486DX/DX2 data book was not located.
