# Intel iAPX 43204 — Bus Interface Unit

Member of the [Intel iAPX 432 family](../README.md). Issue: [#483](https://github.com/hevangel/ai_hw_engineer/issues/483); family issue [#479](https://github.com/hevangel/ai_hw_engineer/issues/479).

**Status: partial. Two blocks exist in RTL, the address map and the registers (plan stage 1), with simulation, formal proofs and synthesis. There is no working chip yet: no processor bus, arbitration, memory bus or error handling.** First introduced: 1981 (earliest located source dated February 1981 for the 43201/43202/43203; March 1983 preliminary data sheet for the 43204/43205, so their introduction year is unconfirmed and no earlier date is claimed).

Primary sources: 210963-001 (preliminary), 172487-001. Arbitration, the RMW queue and the Force Bad ECC code are missing from the manual and come from Intel's patents US 4,473,880 and US 4,480,307, which describe an embodiment. The processor bus comes from the 43201/43202 data sheet, 171873-001. See the family [source audit](../README.md#sources) for the release decision.

Documents: [specification](spec/spec.md), which also holds the rules shared with the 43205, with transcribed tables in `spec/*.tsv` checked by `scripts/check_interconnect_tables.py`. See also the [implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md) and [formal plan](plans/formal_plan.md). Results are in the [report](report/final_report.md); `scripts/run_all.sh` runs all checks.

Next: stage 2 of the plan, the arbiter. Open: an independent oracle.
