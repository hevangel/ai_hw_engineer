# Intel Pentium Pro

Intel announced the Pentium Pro in **November 1995**
([Microprocessor Report 9-15](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/091501.pdf), 13 November 1995).
Secondary sources give 1 November.

It was the first P6 processor: the first Intel x86 chip that translates instructions into micro-ops and
executes them out of order. The L2 cache sits in the same package on its own full-speed bus.
The Pentium II and III, and much later the Core line, build on this design.

**State: in progress.** The [plan](plans/implementation_plan.md) lists the steps. The out-of-order engine,
branch predictor, integer units, memory order buffer and data cache work and are tested separately
([results](report/final_report.md)). There is no fetch unit or decoder yet, so nothing here runs x86 code.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) ·
[Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Tracker #422](https://github.com/hevangel/ai_hw_engineer/issues/422)
