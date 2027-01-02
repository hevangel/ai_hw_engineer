# DEC CVAX 78034 (`DC341` / `DC580` CVAX-60)

## Overview

- **First introduced:** Late 1987 (`DC341` / `78034-GA`, CMOS-1 2.0 µm, 10–14 MHz) and optical shrink late 1988 (`DC580` CVAX-60 / CVAX+, CMOS-2 1.5 µm, 16.67 MHz).
- **DEC device codes:** `DC341` (`21-24674-01/-13/-14`), `DC580` (`21-24674-15`); 84-pin ceramic chip carrier; ~134,000 active transistors (~180,000 sites).
- **Tracked issues:** [hevangel/ai_hw_engineer#663](https://github.com/hevangel/ai_hw_engineer/issues/663) (member of [#643](https://github.com/hevangel/ai_hw_engineer/issues/643)); overlapping tracker [#632](https://github.com/hevangel/ai_hw_engineer/issues/632) (parent [#629](https://github.com/hevangel/ai_hw_engineer/issues/629)).

## Why This Chip Is Important

CVAX (`78034`) was DEC's second-generation single-chip VAX processor and the
workhorse CPU of the MicroVAX 3500–3900, VAXstation 3100, and VAX 6000
Models 200/300. Compared to the MicroVAX 78032, CVAX added an on-chip **1 KB
2-way set-associative physical write-through I/D cache** (`CADR`/`MSER`), a
**28-entry Translation Buffer**, a **12-byte instruction prefetch buffer**, and
**6 hardware COBOL/string instructions** (`CMPC3`, `CMPC5`, `LOCC`, `SKPC`,
`SCANC`, `SPANC`).

## Documents

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Verification Testplan](plans/testplan.md)
- [Formal Verification Plan](plans/formal_plan.md)
- [Final Verification Report](report/final_report.md)
- Companion FPU: [CFPA 78134 (`DC513` / `DC581`)](../dec_78134/README.md)

## Sources

- Fox, T. F., Cronowski, P. E., Jain, A. K., Leary, B. M., & Miner, D. G. (August 1988). *The CVAX 78034 Chip, a 32-bit Second-generation VAX Microprocessor*. Digital Technical Journal, No. 7, 95–106.
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987).
- DEC *Digital Semiconductor Databook*, Vol. 2 (1987, 1989).
- Bob Supnik, *CVAX (1987)* ([cvax.html](https://simh.trailing-edge.com/semi/cvax.html)).

## Scope and Limitations

Models the CVAX 187-instruction ISA (181-op MicroVAX subset + 6 native string
ops), 1 KB 2-way write-through I/D cache with `CADR`/`MSER`, 28-entry TB,
12-byte prefetch buffer, `SID = 0x0A00_0006`, and `dec_78134` CFPA coprocessor
in synthesizable SystemVerilog. Host **SIMH `/usr/bin/vax` V3.8-1 (KA655)**
serves as a direct CVAX+CFPA independent oracle. Does not model physical 84-pin
ceramic electrical timing, 1T-DRAM refresh, or full KA655 board peripherals.
