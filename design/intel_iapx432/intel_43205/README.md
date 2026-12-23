# Intel iAPX 43205 — Memory Control Unit

Member of the [Intel iAPX 432 family](../README.md). Issue: [#484](https://github.com/hevangel/ai_hw_engineer/issues/484); family issue [#479](https://github.com/hevangel/ai_hw_engineer/issues/479).

**Status: specification written; the storage side, the memory bus side, and error reporting and recovery are built in RTL and tested together, with two master and checker pairs on two buses. There is no top level with pads and no independent oracle, so there is no complete chip.** First introduced: 1981 (earliest located source dated February 1981 for the 43201/43202/43203; March 1983 preliminary data sheet for the 43204/43205, so their introduction year is unconfirmed and no earlier date is claimed).

Primary sources: 210963-001 (preliminary), 172487-001. See the family [source audit](../README.md#sources) for the release decision.

Documents: [specification](spec/spec.md), with transcribed tables in `spec/*.tsv` checked by `../intel_43204/scripts/check_interconnect_tables.py`. Shared bus and recovery rules are in the [43204 specification](../intel_43204/spec/spec.md). See also the [implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md) and [report](report/final_report.md). Run all checks with `scripts/run_all.sh`.

Open: check bit polarity (K3), lock size (K10), storage cycle length (K26), reply latency (K37), the ABCHK check, and an independent oracle.
