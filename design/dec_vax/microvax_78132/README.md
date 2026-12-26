# DEC MicroVAX 78132 (`DC337` / `78132-GA`)

## Overview

- **First introduced:** May 1985 (companion floating-point accelerator for the MicroVAX 78032 in the MicroVAX II / `KA630-AA`).
- **DEC device codes:** `DC337`, `78132-GA`, purchase number `21-22797-01`.
- **Technology:** DEC ZMOS (3.0 µm NMOS, two layers of aluminum interconnect), 32,141 transistors on an 8.4 × 6.6 mm die, 68-pin surface-mounted leaded chip carrier, 40 MHz input clock (100 ns microcycle, four 25 ns phases).
- **Tracked issues:** [hevangel/ai_hw_engineer#631](https://github.com/hevangel/ai_hw_engineer/issues/631) (member of [#629](https://github.com/hevangel/ai_hw_engineer/issues/629)); overlapping tracker [#655](https://github.com/hevangel/ai_hw_engineer/issues/655) (member of [#640](https://github.com/hevangel/ai_hw_engineer/issues/640)).

## Why This Chip Is Important

The MicroVAX 78132 offloaded 61 of the 70 floating-point instructions in the
MicroVAX subset of the VAX ISA (`F_floating`, `D_floating`, and `G_floating`)
plus 9 integer multiply/divide instructions over the shared DAL bus, giving
MicroVAX II workstations hardware floating-point performance comparable to
larger VAX-11 systems.

## Documents

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Verification Testplan](plans/testplan.md)
- [Formal Verification Plan](plans/formal_plan.md)
- [Final Verification Report](report/final_report.md)
- Host CPU: [MicroVAX 78032 (`DC333`)](../microvax_78032/README.md)

## Sources

- Bidermann, W. R., Fisher, A., Leary, B. M., Simcoe, R. J., & Wheeler, W. R. (March 1986). *The MicroVAX 78132 Floating Point Chip*. Digital Technical Journal, 1(2), 25–37.
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987).
- DEC *Digital Semiconductor Databook* (1986; 1987 Vol. 1).
- [MicroVAX 78032 / 78132 — Wikipedia](https://en.wikipedia.org/wiki/MicroVAX_78032).

## Scope and Limitations

This model implements the VAX `F_floating`, `D_floating`, and `G_floating`
arithmetic, conversion, comparison, and extended-multiply-integerize
datastructures plus accelerated 32-bit signed integer multiply/divide using a
synthesizable multi-cycle SystemVerilog command/response interface matching the
MicroVAX 78032 coprocessor contract. It does not reproduce the original 4-phase
40 MHz clock pins or exact microcycle latencies.
