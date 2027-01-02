# DEC CMCTL (`DC357` / `DC557`, `78588-GA`)

Member of the [DEC CVAX (`78034`) Chipset & SOC Family](../README.md).

## Overview

The **CMCTL** (CVAX Memory Controller) is the DRAM controller in DEC's 1987 CVAX (`78034`) chipset, used in the MicroVAX 3500/3600/3800/3900 (KA650/KA655) and related VAX systems. It manages single- and multi-transfer reads and writes from the CVAX CPU and DMA devices across up to 16 DRAM banks with 39-bit (32+7) SEC-DED ECC protection.

## Historical Context & Revision Notes

- **First introduced:** 1987 (CVAX chipset).
- **Part identification:** `DC357` / `78588-GA` (`21-25091-01`, standard) and `DC557` (60 ns CMOS-2 shrink).
- **Erratum:** The 1987 Vol. 1 databook misprints `DC5003` (`78584-GA` DYRC) as `DC357`.
- **Tracking issue:** [`#669`](https://github.com/hevangel/ai_hw_engineer/issues/669) (parent family [`#643`](https://github.com/hevangel/ai_hw_engineer/issues/643)).

## Primary Sources

- DEC *Digital Semiconductor Databook* (1986; 1987 Vol. 2; 1989 Vol. 2).
- DEC *Rigel G-Chip (`DC561`) Engineering Specification* (cross-reference for `DC557`).
- Host SIMH `/usr/bin/vax` V3.8-1 (KA655) register behavior oracle.

## Documentation & Files

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Formal Plan](plans/formal_plan.md)
- [Test Plan](plans/testplan.md)
- [Verification Report](report/final_report.md)
- [Package](src/dec_cmctl_pkg.sv), [ECC Core](src/dec_cmctl_ecc.sv), [Controller RTL](src/dec_cmctl.sv)

## Quick Reproduction

```sh
./design/dec_cvax/dec_cmctl/scripts/run_all.sh
```
