# Intel iAPX 43204 — Bus Interface Unit

Member of the [Intel iAPX 432 family](../README.md). Issue: [#483](https://github.com/hevangel/ai_hw_engineer/issues/483); family issue [#479](https://github.com/hevangel/ai_hw_engineer/issues/479).

**Status: specification and plans written, stage 0 of the plan done. No RTL, simulation, formal proof or synthesis exists.** First introduced: 1981 (earliest located source dated February 1981 for the 43201/43202/43203; March 1983 preliminary data sheet for the 43204/43205, so their introduction year is unconfirmed and no earlier date is claimed).

Primary sources: 210963-001 (preliminary), 172487-001. Arbitration, the RMW queue and the Force Bad ECC code are missing from the manual and come from Intel's patents US 4,473,880 and US 4,480,307, which describe an embodiment. The processor bus comes from the 43201/43202 data sheet, 171873-001. See the family [source audit](../README.md#sources) for the release decision.

Documents: [specification](spec/spec.md), which also holds the rules shared with the 43205, with transcribed tables in `spec/*.tsv` checked by `scripts/check_interconnect_tables.py`. See also the [implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md) and [formal plan](plans/formal_plan.md). The report and the run scripts are still templates.

Next: stage 1 of the plan, the address map, which is the first RTL. Open: an independent oracle, and one recovery rule (J24) on which the finished 43205 still differs.
