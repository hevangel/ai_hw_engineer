# Intel iAPX 43205 — Memory Control Unit

Member of the [Intel iAPX 432 family](../README.md). Issue: [#484](https://github.com/hevangel/ai_hw_engineer/issues/484); family issue [#479](https://github.com/hevangel/ai_hw_engineer/issues/479).

**Status: built in RTL with the documented pads and tested, as a master and checker pair at the pins and as two pairs on two buses inside. Not complete: the ABCHK check, Ripplemode and the row crossing check are missing, and there is no independent oracle.** First introduced: 1981 (earliest located source dated February 1981 for the 43201/43202/43203; March 1983 preliminary data sheet for the 43204/43205, so their introduction year is unconfirmed and no earlier date is claimed).

Primary sources: 210963-001 (preliminary), 172487-001. See the family [source audit](../README.md#sources) for the release decision.

Documents: [specification](spec/spec.md), with transcribed tables in `spec/*.tsv` checked by `../intel_43204/scripts/check_interconnect_tables.py`. Shared bus and recovery rules are in the [43204 specification](../intel_43204/spec/spec.md). See also the [implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md) and [report](report/final_report.md). Run all checks with `scripts/run_all.sh`.

Open: check bit polarity (K3), lock size (K10), storage cycle length (K26), reply latency (K37), INIT phases at the pins (K54), the ABCHK check (K56), an error report that ends after the permanent error window (K57, RTL to be changed), and an independent oracle.
