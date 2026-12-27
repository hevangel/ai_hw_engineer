# DEC CFPA 78134 (`DC513` / `DC581` CFPA-60)

## Overview

- **First introduced:** Late 1987 (`DC513` / `78134-GA`, CMOS-1 2.0 µm) and optical shrink late 1988 (`DC581` CFPA-60, CMOS-2 1.5 µm).
- **DEC device codes:** `DC513` (`21-26604-01/-02/-03`), `DC581` (CFPA-60); 68-pin SMD chip carrier.
- **Transistor-count discrepancy:** Bob Supnik's CVAX history lists ~34,000 transistors for `DC513` and ~60,000 for `DC581`, whereas McLellan et al. (*DTJ* No. 7, Aug 1988) report ~65,000 transistors for CFPA (likely total transistor sites vs active transistors).
- **Tracked issues:** [hevangel/ai_hw_engineer#664](https://github.com/hevangel/ai_hw_engineer/issues/664) (member of [#643](https://github.com/hevangel/ai_hw_engineer/issues/643)).

## Why This Chip Is Important

The CFPA (`78134`) brought CMOS floating-point acceleration to the CVAX chipset,
introducing **16-bit/cycle radix-16 multiply retirement** (4× faster per bit
than the 4-bit/cycle/1-bit-per-cycle ZMOS `78132` era) and **2-bit/cycle
radix-4 divide** across VAX `F_floating`, `D_floating`, and `G_floating` plus
accelerated signed integer multiply/divide.

## Documents

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Verification Testplan](plans/testplan.md)
- [Formal Verification Plan](plans/formal_plan.md)
- [Final Verification Report](report/final_report.md)
- Host CPU: [CVAX 78034 (`DC341` / `DC580`)](../dec_78034/README.md)

## Sources

- McLellan, E. J., Wolrich, G. M., & Wodlowski, R. A. (August 1988). *Development of the CVAX Floating Point Chip*. Digital Technical Journal, No. 7, 109–120.
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987).
- DEC *Digital Semiconductor Databook*, Vol. 2 (1987, 1989).
- Bob Supnik, *CVAX (1987)* ([cvax.html](https://simh.trailing-edge.com/semi/cvax.html)).

## Scope and Limitations

Implements `F_floating`, `D_floating`, and `G_floating` arithmetic, conversions,
comparisons, `EMODF`/`D`/`G`, and signed 32-bit integer `MULL`/`DIVL`/`EMUL`/`EDIV`
using a **4-cycle radix-16 (64×16) multiplier** and **32-cycle radix-4 (128÷64)
divider** behind a synchronous command/response interface. Does not reproduce
the original 68-pin SMD electrical timing or dedicated physical control-bus pins.
