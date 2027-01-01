# DEC SSC (`DC511` / `DC551`, `78322-GA` / `78332-GA`)

Member of the [DEC CVAX (`78034`) Chipset & SOC Family](../README.md).

## Historical Context

- **First introduced:** 1987 (CVAX chipset).

The **DEC System Support Chip (`SSC`, `DC511` / `78322-GA` `21-24942-03`, and `DC551` / `78332-GA` `21-24942-01`)** integrates the common board-level support logic for MicroVAX and CVAX systems (`KA650`/`KA655`, etc.): relocatable CSR base (`SSCBR`), configuration register (`SSCCR` with battery-low status), CDAL bus timeout generator (`CDAL_BTO`), 4-bit diagnostic LED output, two 32-bit programmable interval timers (`TCR0/1`, `TIR0/1`, `TNIR0/1`, `TIVR0/1`), two bus address-match/strobe comparators (`AD0MAT/MSK`, `AD1MAT/MSK`), 1 KB battery-backed NVRAM (`+0x400..+0x7FF`), and the console serial UART / `TODR` time-of-day interface.

## Part & Revision Notes

- `DC511` (`78322-GA`, `21-24942-03`) and `DC551` (`78332-GA`, `21-24942-01`) share the same programmer-visible KA650/KA655 SSC register contract; speed/package differences between `DC511` and `DC551` are outside this synchronous RTL abstraction.

## Issue Tracking

- Chip sub-issue: [hevangel/ai_hw_engineer#667](https://github.com/hevangel/ai_hw_engineer/issues/667)
- Family parent: [hevangel/ai_hw_engineer#643](https://github.com/hevangel/ai_hw_engineer/issues/643)

## Documents

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Formal Plan](plans/formal_plan.md)
- [Final Verification Report](report/final_report.md)

## Quick Reproduction

```sh
./design/dec_cvax/dec_ssc/scripts/run_all.sh
```

## Sources

- DEC *Digital Semiconductor Databook* (1986; 1987 Vol. 2; 1989 Vol. 2).
- DEC *KA650/KA655 CPU Module Technical Manuals*.
- Host independent oracle: SIMH `/usr/bin/vax` V3.8-1 (MicroVAX 3900 / KA655).
