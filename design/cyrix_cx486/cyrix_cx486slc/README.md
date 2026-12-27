# Cyrix Cx486SLC

**First introduced: 1992*** (earliest located data sheet: [Cx486SLC data sheet, February 1992](https://bitsavers.mirrorservice.org/components/cyrix/Cyrix_Cx486SLC_Data_Sheet_Feb92.pdf)).

The SLC brought 486 instructions and an on-chip cache to 386SX board designs, notably notebooks. It is important as Cyrix's entry into x86 processors, built as its own
design rather than a second-source part. Member of the
[Cx486 family](../README.md), [issue #408](https://github.com/hevangel/ai_hw_engineer/issues/408).

The model top is [`cyrix_cx486slc`](src/cyrix_cx486slc.sv) with 386SX-compatible pins (`a_o[23:1]`, `d_o/d_i[15:0]`, `bhe_n`, `ble_n`).

- [Specification and assumptions](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md)
- [Final report](report/final_report.md)

```bash
bash design/cyrix_cx486/cyrix_cx486slc/scripts/run_all.sh   # needs the Linux media variables
```
