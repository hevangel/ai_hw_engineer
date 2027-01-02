# DEC CVAX (`78034`) Chipset & SOC Family

Canonical family directory for Digital Equipment Corporation (DEC) second-generation CMOS VAX microprocessors, floating-point accelerators, and CVAX-bus support chips.

## Historical Context

Introduced in late 1987 (shipping inside the MicroVAX 3500/3600 "Mayfair" and later MicroVAX 3800/3900 `KA655` and VAX 6000 Model 200/300), the **CVAX (`78034` / `DC341`)** moved the single-chip VAX from 3.0 µm ZMOS (MicroVAX 78032) to 2.0 µm CMOS-1 (and later the 1.5 µm CMOS-2 `DC580` CVAX-60 / CVAX+ optical shrink). CVAX added a **1 KB on-chip 2-way set-associative physical write-through I/D cache** (`CADR`/`MSER`), a **28-entry fully associative Translation Buffer**, a **12-byte instruction prefetch buffer**, and **6 hardware COBOL/string instructions** (`CMPC3`, `CMPC5`, `LOCC`, `SKPC`, `SCANC`, `SPANC`), raising performance to ~3× MicroVAX II (~2.7–3.8 VUP).

The companion **CFPA (`78134` / `DC513`)** CMOS floating-point accelerator (and `DC581` CFPA-60 optical shrink) paired with CVAX over a dedicated control/data bus, retiring **16 bits per cycle** in multiply and **2 bits per cycle** in divide for `F_floating`, `D_floating`, and `G_floating` arithmetic plus accelerated integer multiply/divide.

## Issue Tracking

- Family tracker: [hevangel/ai_hw_engineer#643](https://github.com/hevangel/ai_hw_engineer/issues/643)
- Overlapping CPU lineage entry: [hevangel/ai_hw_engineer#632](https://github.com/hevangel/ai_hw_engineer/issues/632) (parent [#629](https://github.com/hevangel/ai_hw_engineer/issues/629))

## Member Ledger

| Year | Member | DEC Code | Role | Issues | Status | Folder |
| ---: | --- | --- | --- | --- | --- | --- |
| 1987–1988 | CVAX 78034 / CVAX-60 | `DC341` / `DC580` | CMOS-1/2 VAX CPU (1 KB I/D cache, 28-entry TB, 12B prefetch, 187 ops) | [#663](https://github.com/hevangel/ai_hw_engineer/issues/663), [#632](https://github.com/hevangel/ai_hw_engineer/issues/632) | Verified (PR #736) | [dec_78034](dec_78034/README.md) |
| 1987–1988 | CFPA 78134 / CFPA-60 | `DC513` / `DC581` | CMOS-1/2 floating-point accelerator (16b/cyc mul, 2b/cyc div) | [#664](https://github.com/hevangel/ai_hw_engineer/issues/664) | Verified (PR #736) | [dec_78134](dec_78134/README.md) |
| 1987 | CVAX Clock | `DC509` / `78135-GA` | Timing controller | [#666](https://github.com/hevangel/ai_hw_engineer/issues/666) | Verified (AI) | [dec_dc509](dec_dc509/README.md) |
| 1987 | SSC | `DC511` / `DC551` | System Support Chip | [#667](https://github.com/hevangel/ai_hw_engineer/issues/667) | Verified (AI) | [dec_ssc](dec_ssc/README.md) |
| 1987 | CMCTL | `DC357` / `DC557` | CVAX Memory Controller | [#669](https://github.com/hevangel/ai_hw_engineer/issues/669) | Verified (AI) | [dec_cmctl](dec_cmctl/README.md) |
| 1987 | CQBIC | `DC527` / `78711-GA` | CVAX Q22-Bus Interface Chip | [#671](https://github.com/hevangel/ai_hw_engineer/issues/671) | Verified (AI) | [dec_cqbic](dec_cqbic/README.md) |
| 1990 | SOC | `DC222` | Single-chip CMOS-3 CVAX + CFPA + 8 KB cache | [#672](https://github.com/hevangel/ai_hw_engineer/issues/672) | Planned | *(planned)* |

## Primary References

- Fox, T. F., Cronowski, P. E., Jain, A. K., Leary, B. M., & Miner, D. G. (August 1988). *The CVAX 78034 Chip, a 32-bit Second-generation VAX Microprocessor*. Digital Technical Journal, No. 7, 95–106.
- McLellan, E. J., Wolrich, G. M., & Wodlowski, R. A. (August 1988). *Development of the CVAX Floating Point Chip*. Digital Technical Journal, No. 7, 109–120.
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987).
- DEC *Digital Semiconductor Databook*, Vol. 2 (1987, 1989).
- Bob Supnik, *CVAX (1987)*, SIMH Semiconductor History ([cvax.html](https://simh.trailing-edge.com/semi/cvax.html)).
