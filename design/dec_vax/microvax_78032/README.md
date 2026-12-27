# DEC MicroVAX 78032 (`DC333` / `78032-GA`)

## Overview

- **First introduced:** May 1985 (shipped in the MicroVAX II / `KA630-AA` system).
- **DEC device codes:** `DC333`, `78032-GA`, purchase numbers `21-20887-01/-04/-05/-06`.
- **Technology:** DEC ZMOS (3.0 µm NMOS, two layers of aluminum interconnect), ~125,000 transistors on an 8.7 × 8.6 mm die, 68-pin surface-mounted leaded chip carrier, 5 MHz (200 ns microcycle).
- **Tracked issues:** [hevangel/ai_hw_engineer#630](https://github.com/hevangel/ai_hw_engineer/issues/630) (member of [#629](https://github.com/hevangel/ai_hw_engineer/issues/629)); overlapping tracker [#653](https://github.com/hevangel/ai_hw_engineer/issues/653) (member of [#640](https://github.com/hevangel/ai_hw_engineer/issues/640)).

## Why This Chip Is Important

The MicroVAX 78032 was DEC's first single-chip microprocessor implementation
of the 32-bit VAX architecture, delivering roughly 0.9× the integer performance
of the multi-rack VAX-11/780 at desktop cost and power. It was also the first
semiconductor device registered for mask-work protection under the US
Semiconductor Chip Protection Act of 1984.

## Documents

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Verification Testplan](plans/testplan.md)
- [Formal Verification Plan](plans/formal_plan.md)
- [Final Verification Report](report/final_report.md)
- Companion FPU: [MicroVAX 78132 (`DC337`)](../microvax_78132/README.md)

## Sources

- Dobberpuhl, D. W., Supnik, R. M., & Witek, R. T. (March 1986). *The MicroVAX 78032 Chip, A 32-Bit Microprocessor*. Digital Technical Journal, 1(2), 13–24.
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987).
- DEC *KA630-AA CPU Module User's Guide* (`EK-KA630-UG-001`, February 1986).
- DEC *Digital Semiconductor Databook* (1986; 1987 Vol. 1).
- [MicroVAX 78032 — Wikipedia](https://en.wikipedia.org/wiki/MicroVAX_78032) (date/physical cross-check).
- [DEC Semiconductor Chips — Computer History Wiki](https://gunkies.org/wiki/DEC_Semiconductor_Chips).

## Scope and Limitations

This model targets **architectural and MicroVAX-subset functional fidelity** in
synthesizable SystemVerilog with a synchronous transaction-level DAL bus
interface, an 8-byte instruction prefetch buffer, 8-entry translation buffer,
and coprocessor port to `dec_78132`. It does **not** reproduce the original
ZMOS microcode ROM, 4-phase 200 ns analog clock timing, or electrical pin
characteristics.
