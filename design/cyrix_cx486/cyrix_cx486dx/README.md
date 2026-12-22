# Cyrix Cx486DX

**First introduced: 1993*** ([Microprocessor Report, 23 August 1993](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/071101.pdf): sampling had begun and the formal
announcement was expected that autumn).

The Cx486DX was Cyrix's first processor for the 486 socket with an on-chip FPU,
competing directly with the Intel 486DX. Member of the
[Cx486 family](../README.md), [issue #410](https://github.com/hevangel/ai_hw_engineer/issues/410).

[`cyrix_cx486dx`](src/cyrix_cx486dx.sv) is the transaction-level top;
[`cyrix_cx486dx_native32`](src/cyrix_cx486dx_native32.sv) adds the 486-style
32-bit pin bus.

- [Specification and assumptions](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md)
- [Final report](report/final_report.md)

```bash
bash design/cyrix_cx486/cyrix_cx486dx/scripts/run_all.sh   # needs the Linux media variables
```
