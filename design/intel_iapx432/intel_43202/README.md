# Intel iAPX 43202 — GDP execution unit

Member of the [Intel iAPX 432 family](../README.md). Issue: [#481](https://github.com/hevangel/ai_hw_engineer/issues/481); family issue [#479](https://github.com/hevangel/ai_hw_engineer/issues/479).

**Status: processor bus, address unit, context registers, integer and floating-point arithmetic in RTL (up to stage 7 of 12 of the joint plan, and part of stage 8). With the 43201 blocks they run programs of all data operators and 29 object operators, CALL and RETURN included, with context-level fault handlers and tracing. The timers and pads do not exist yet.** First introduced: 1981 (earliest located source dated February 1981 for the 43201/43202/43203; March 1983 preliminary data sheet for the 43204/43205, so their introduction year is unconfirmed and no earlier date is claimed).

Primary sources: 171860-004 (Release 3.2 architecture), 171873-001 data sheet. See the family [source audit](../README.md#sources) for the release decision.

Documents:

- [Specification](spec/spec.md): Release 3.2 object representation, descriptor layouts, all 16 system objects, object types and type rights, object locks, fault codes, and an assumption and discrepancy ledger. In progress.
- [Descriptor and status-word bit layouts](spec/gdp_r32_formats.tsv), [system object fields](spec/gdp_r32_system_objects.tsv), the [type 0 fault list](spec/gdp_r32_faults.tsv), the [fault area layouts](spec/gdp_r32_fault_areas.tsv), the [fault groups and object operator fault lists](spec/gdp_r32_object_faults.tsv), the [data operator fault table](spec/gdp_r32_data_faults.tsv), the [signed-zero table](spec/gdp_r32_signed_zeros.tsv), the [object operator algorithms](spec/object_operators.md), the [processor behaviour](spec/processor_behaviour.md) (addressing, caches, scheduling, initialization) and the [interprocessor messages](spec/gdp_r32_ipcs.tsv).
- [Memory accesses](spec/memory_accesses.md): lengths, order, and what another processor can see.
- Table checks: `python3 scripts/check_formats.py`, `python3 scripts/check_object_faults.py`, which cross-checks the per-operator fault lists, `python3 scripts/check_ipcs.py`, which checks the messages against Figure 6-1, and `python3 scripts/check_fp.py`, which compares the floating-point rules with IEEE 754 results from the host (all currently 0 errors).
- [Model of the data operators](scripts/gdp_model.py): exact integers and the host's x87 unit. It agrees with the AdaPX emulator ([comparison](../intel_43201/spec/spec.md#62-comparison-with-the-running-emulator)).
- [Exact model of floating point](scripts/gdp_float.py), compared with the host's x87 unit by `scripts/check_float.py`, which `run_all.sh` runs.
- The shared GDP operator set and encodings are in the [43201 specification](../intel_43201/spec/spec.md).
- [Model of object addressing](scripts/gdp_address.py), compared with AdaPX by `python3 scripts/check_address.py PATH/libadapx.so` (about 25 seconds).
- RTL: `src/intel_43202_bus.sv`, with its counterpart `intel_43201_monitor.sv` in the 43201, and `src/intel_43202_address.sv` with `src/intel_43202_cache.sv`; `src/intel_43202_execute.sv` with the integer unit, the floating-point unit `src/intel_43202_fpu.sv` and the context registers. Results: [report](report/final_report.md). All checks: `scripts/run_all.sh`, about four minutes.
- Plans for both chips together: [implementation](../intel_43201/plans/implementation_plan.md), [test](../intel_43201/plans/testplan.md), [formal](../intel_43201/plans/formal_plan.md).
