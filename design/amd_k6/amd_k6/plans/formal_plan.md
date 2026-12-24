# AMD-K6 formal plan

Run by `scripts/run_formal.sh` with Yosys `sat`. Each proof has a cover that must
be reachable, so that it cannot pass because its assumptions exclude everything.

| Unit | Properties | Kind |
| --- | --- | --- |
| `k6_operand` | For every needed byte, a ready operand is the value of the youngest older operation that writes that byte, or of the register file if there is none; it is not ready without that value, and does not wait if one source has all bytes | Any contents of the scheduler |
| `k6_sched` | Listed below | Induction, without a limit in clocks |

Scheduler, properties written at the end of `src/k6_sched.sv`:

1. **Issue.** The issued load, store and operation for unit X are the oldest waiting
   ones of their kind; unit Y gets a younger one that it can run. Each stage of
   each unit holds one operation. Loads stay in order, and so do stores.
2. **Renaming.** A result does not change after it is there. The register file gets
   it only when everything older is finished without a fault or wrong branch, so
   no older operation can still read the register or write it later. Until then
   the entry keeps its byte marks, and `k6_operand` finds it. Together these mean
   that an operation reads what it would read in program order.
3. **Retirement.** Groups leave in the order in which they came, and none is lost.
   A group leaves finished, or with everything behind it discarded.
4. **Branches.** None passes row 4 undecided, except behind a fault or another
   wrong branch. After a wrong one nothing enters before the abort.

Not proven: that the scheduler never stops (simulation found three such
deadlocks, see the report), and the units' results, which are compared in simulation.

Planned: bus unit (step 4), test port (step 9).
