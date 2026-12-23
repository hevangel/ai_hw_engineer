# Datapoint 2200 implementation plan

Issue: https://github.com/hevangel/ai_hw_engineer/issues/446

| Step | Result | State |
|---|---|---|
| 1. Sources, hashes, conflicts between them | `spec/spec.md` | done |
| 2. Board netlist simulator (74xx packages, 1405 memory) | `oracle/netlist/` | done |
| 3. Scheduler, processor, memory cards from the drawings | `src/dp_scheduler.sv`, `dp_processor.sv` and parts, `dp_memory*.sv` | done |
| 4. Phase-by-phase lockstep of 3 against 2 | `oracle/netlist/lockstep.cpp` | done |
| 5. Display, keyboard, speaker, cassette, restart loader | `src/dp_*.sv` | done |
| 6. Whole machine and its simulator | `src/datapoint_2200_top.sv`, `host/simulator.cpp` | done |
| 7. Tests, formal, synthesis, mutation, original software | see the [test plan](testplan.md) | see the [report](../report/final_report.md) |
| 8. Browser panel, functional | `host/server.py`, `host/web/` | see the report |
| 9. Visual polish of the panel | separate stage, not started | open |

The specification was written after steps 2–6, from notes taken while reading
the drawings, not before the RTL as the repository asks.

Nothing is reused from `design/intel_mcs8/intel_8008`: the 8008 is a descendant
of this machine, and `report/datapoint_vs_8008.md` compares them.
