# DEC VAX Microprocessor Family

Canonical family directory for Digital Equipment Corporation (DEC) VLSI VAX
microprocessor and coprocessor reconstructions.

## Historical Context

Following the multi-board TTL VAX-11/780 (1977), gate-array VAX-11/750 (1980),
and Am2901 bit-slice VAX-11/730 (1982), DEC moved the 32-bit VAX instruction
set architecture (ISA) into proprietary NMOS and CMOS VLSI silicon. The first
single-chip VAX CPU to ship was the **MicroVAX 78032** (`DC333`) paired with
the **MicroVAX 78132** (`DC337`) floating-point coprocessor, introduced in May
1985 inside the MicroVAX II (`KA630`). Succeeding generations — V-11
("Scorpio"), CVAX/SOC, Rigel, Mariah, and NVAX/NVAX+/NV5 — carried the VAX line
through 1996.

## Issue Tracking

Family tracker: [hevangel/ai_hw_engineer#629](https://github.com/hevangel/ai_hw_engineer/issues/629).
Overlapping detailed chipset tracker for the first-generation pair:
[hevangel/ai_hw_engineer#640](https://github.com/hevangel/ai_hw_engineer/issues/640).

## Member Ledger

| Year | Member | DEC Code | Role | Issues | Status | Folder |
| ---: | --- | --- | --- | --- | --- | --- |
| 1985 (May) | MicroVAX 78032 | `DC333` / `78032-GA` | 32-bit VAX CPU (ZMOS 3.0 µm) | [#630](https://github.com/hevangel/ai_hw_engineer/issues/630), [#653](https://github.com/hevangel/ai_hw_engineer/issues/653) | In progress | [microvax_78032](microvax_78032/README.md) |
| 1985 (May) | MicroVAX 78132 | `DC337` / `78132-GA` | Floating-point coprocessor (ZMOS 3.0 µm) | [#631](https://github.com/hevangel/ai_hw_engineer/issues/631), [#655](https://github.com/hevangel/ai_hw_engineer/issues/655) | In progress | [microvax_78132](microvax_78132/README.md) |
| 1987 | CVAX 78034 | `DC341` / `DC580` | CMOS-1/2 VAX CPU | [#632](https://github.com/hevangel/ai_hw_engineer/issues/632), [#663](https://github.com/hevangel/ai_hw_engineer/issues/663) | Planned | *(planned)* |
| 1989 | Rigel REX520 | `DC520` | CMOS-2 pipelined VAX CPU | [#710](https://github.com/hevangel/ai_hw_engineer/issues/710), [#673](https://github.com/hevangel/ai_hw_engineer/issues/673) | Planned | *(planned)* |
| 1990 | Mariah CPU | `DC595` (see note) | CMOS-3 write-back cache VAX CPU | [#711](https://github.com/hevangel/ai_hw_engineer/issues/711), [#681](https://github.com/hevangel/ai_hw_engineer/issues/681) | Planned | *(planned)* |
| 1991 | NVAX | `DC246` / `DC1001` | CMOS-4 macropipelined VAX CPU | [#633](https://github.com/hevangel/ai_hw_engineer/issues/633), [#685](https://github.com/hevangel/ai_hw_engineer/issues/685) | Planned | *(planned)* |

*Part-number note:* Issue `#711` titles Mariah as `DC592`; DEC's semiconductor
catalog and Bob Supnik's SIMH history identify `DC592` as the Rigel Cache
Controller (`COW`) and `DC595` as the Mariah CPU (`DC596` FPA, `DC598` Clock).
This discrepancy is preserved for verification when Mariah work begins.

## Primary References

- Dobberpuhl, D. W., Supnik, R. M., & Witek, R. T. (March 1986). *The MicroVAX 78032 Chip, A 32-Bit Microprocessor*. Digital Technical Journal, 1(2), 13–24.
- Bidermann, W. R., Fisher, A., Leary, B. M., Simcoe, R. J., & Wheeler, W. R. (March 1986). *The MicroVAX 78132 Floating Point Chip*. Digital Technical Journal, 1(2), 25–37.
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987).
- DEC *KA630-AA CPU Module User's Guide* (`EK-KA630-UG-001`, February 1986).
- DEC *Digital Semiconductor Databook* (1986; 1987 Vol. 1).
