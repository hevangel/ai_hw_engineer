# Test Plan: intel_43204

**Status: stages 0 and 1 run, see the [report](../report/final_report.md); the others are planned.** The stages are those of the [implementation plan](implementation_plan.md). Tests are self-checking and run in Verilator. Expected values come from the tables in `spec/`, not from the RTL.

| Stage | Test | Content |
| --- | --- | --- |
| 0 | Table checks | Access word table; the arbitration example of US 4,473,880 (already checked) |
| 1 | `tb_intel_43204_map` | Every interleave mask, bus ID and boundary offset with every length. Each byte goes to exactly one bus. Both ranges, and register addresses including "my-BIU" |
| 1 | `tb_intel_43204_regs` | Every field of `biu_registers.tsv`: INIT value, access right, reserved bits. All parameters of `biu_init.tsv` |
| 2 | `tb_intel_43204_arbiter` | 2 to 8 arbiters on shared lines, checked against a model of the patent's rules. Its example must match in winner and cycle. One winner at a time; first come, first served; retry slots |
| 3 | `tb_intel_43204_acd` | Processor model with every access type and length, random stretch, cancel, overlapped writes, IPC signals in every state |
| 4 | `tb_intel_43204_bus` | Four BIUs and two real 43205 cores on one bus. Random traffic against a byte model, locks with several waiting processors, registers of other modules, timeout |
| 5 | `tb_intel_43204_dual` | Two processors with two BIUs each, two buses. Every offset and length across a boundary, odd starts, errors in either half, interprocessor messages with both bus states |
| 6 | `tb_intel_43204_recovery` | Every error type from every kind of node, once and twice. Every case of a half-finished access. Memory compared with the model afterwards. Every bus state transition with SPARE |
| 7 | `tb_intel_43204_shadow` | A fault on each compared pin. Marrying and splitting as the manual describes. Both modules compared each clock, and failure of either one |
| 8 | `tb_intel_43204` | Pads only: inputs valid just around their clock edge, outputs change only at theirs, no pin with two drivers, INIT, power-up state |
| 9 | Joint system test | Two processor modules, two buses, two memory modules through their pads. Loss of a bus and of a module during traffic, with no access lost |

From stage 4 the 43205 takes the place of a memory model. The BIU models in the 43205 tests are kept, so that the 43205 can still be tested alone.

## Rules for every stage

- Faults are put into copies of the RTL one at a time. The unmodified RTL must pass the same test first. A missed fault extends the test or is explained in the report.
- Tests start from random power-up state and run with at least three seeds.
- A new test counts how often each case it claims to cover has happened, and fails if one never did.
- Parts that do not depend on each other run in parallel, each in about a minute.
- Tool warnings that point to a defect, such as double drivers, stop the script.

## Not planned

Real iAPX 432 software needs a processor or an executable reference first. Cycle-exact processor bus timing is not documented.
