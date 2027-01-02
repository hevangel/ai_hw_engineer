# DEC CQBIC (`DC527` / `78711-GA`)

Member of the [DEC CVAX (`78034`) Chipset & SOC Family](../README.md).

## Overview

The **CQBIC** (CVAX Q22-Bus Interface Chip) bridges the CVAX (`78034`) multiplexed pin bus to the DEC Q22-bus in the MicroVAX 3500/3600/3800/3900 (KA650/KA655) and related systems. It provides Q22 I/O and memory-space forwarding, QBMBR-relocated scatter-gather DMA map aliasing, DMA address translation with `LMEAE` and valid-bit enforcement, bus-error capture (`DSER`/`QBEAR`/`DEAR`), and Q22 interrupt priority encoding (`BR4`–`BR7`).

## Historical Context & Part Identification

- **First introduced:** 1987 (CVAX chipset).
- **Part identification:** `DC527` / `78711-GA` (`21-25972-01` v1, `21-25972-02` v2); also cataloged as `DC256` (`21-25972-02`) in DEC material charts.
- **Tracking issue:** [`#671`](https://github.com/hevangel/ai_hw_engineer/issues/671) (parent family [`#643`](https://github.com/hevangel/ai_hw_engineer/issues/643)).

## Primary Sources

- DEC *Digital Semiconductor Databook*, Vol. 2 (1987, 1989).
- DEC *KA650/KA660 CPU Module Technical Manuals* (`EK-KA660-TM-001`, Ch. 9).
- Host SIMH `/usr/bin/vax` V3.8-1 (KA655) register and `QBMBR` aliasing oracle.

## Documentation & Files

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Formal Plan](plans/formal_plan.md)
- [Test Plan](plans/testplan.md)
- [Verification Report](report/final_report.md)
- [Package](src/dec_cqbic_pkg.sv), [RTL](src/dec_cqbic.sv)

## Quick Reproduction

```sh
./design/dec_cvax/dec_cqbic/scripts/run_all.sh
```
