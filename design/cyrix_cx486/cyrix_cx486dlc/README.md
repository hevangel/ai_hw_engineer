# Cyrix Cx486DLC

**First introduced: 1992*** (earliest located data sheet: [Cx486DLC data sheet, order 94076-01, May 1992](https://www.dosdays.co.uk/media/cyrix/Cyrix_Cx486DLC_Data_Sheet_May92.pdf)).

The DLC was the 32-bit desktop counterpart, offering 486 instructions and an on-chip cache to 386DX board designs. It is important as Cyrix's entry into x86 processors, built as its own
design rather than a second-source part. Member of the
[Cx486 family](../README.md), [issue #409](https://github.com/hevangel/ai_hw_engineer/issues/409).

The model top is [`cyrix_cx486dlc`](src/cyrix_cx486dlc.sv) with 386DX-compatible pins (`a_o[31:2]`, `d_o/d_i[31:0]`, `be_n`, `bs16_n`).

- [Specification and assumptions](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md)
- [Final report](report/final_report.md)

```bash
bash design/cyrix_cx486/cyrix_cx486dlc/scripts/run_all.sh   # needs the Linux media variables
```
