# DEC CVAX Clock (`DC509` / `78135-GA`)

Member of the [DEC CVAX (`78034`) Chipset & SOC Family](../README.md).

## Historical Context

Introduced in 1987 alongside the CVAX `78034` (`DC341`) CPU and CFPA `78134` (`DC513`) FPU, the **CVAX Clock (`DC509` / `78135-GA`, purchase number `21-24673-01`)** is a small (~350-transistor, ~1 W) CMOS-1 custom clock generator and synchronizer. Rather than forcing each VLSI chip to derive internal MOS clocks from noisy TTL levels, `DC509` distributes full-swing (0 V–5 V) precision CMOS clock outputs to the CVAX CPU, CFPA, and up to two support chips, plus four MOS/TTL-level clock outputs for external board logic. It also generates the microcycle synchronization signal and synchronizes asynchronous `RESET`, `ERR`, and `RDY` inputs to the processor microcycle.

## Issue Tracking

- Chip sub-issue: [hevangel/ai_hw_engineer#666](https://github.com/hevangel/ai_hw_engineer/issues/666)
- Family parent: [hevangel/ai_hw_engineer#643](https://github.com/hevangel/ai_hw_engineer/issues/643)

## Documents

- [Specification](spec/spec.md)
- [Implementation Plan](plans/implementation_plan.md)
- [Test Plan](plans/testplan.md)
- [Formal Plan](plans/formal_plan.md)
- [Final Verification Report](report/final_report.md)

## Quick Reproduction

```sh
./design/dec_cvax/dec_dc509/scripts/run_all.sh
```

## Sources

- Bob Supnik, *CVAX (1987)*, SIMH Semiconductor History ([cvax.html](https://simh.trailing-edge.com/semi/cvax.html)).
- DEC *Digital Semiconductor Databook*, Vol. 2 (1987, 1989).
- DEC *CVAX Clock Chip Engineering Specification* R3.1 (referenced by #666).
