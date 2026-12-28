# AMD-K6-2 formal plan

`scripts/run_formal.sh`. Proofs are inductive with one step; each has a cover that has to be reachable. The method and
the properties of the shared modules are in the K6's [plan](../../amd_k6/plans/formal_plan.md).

| Name | Module and parameters | What is added |
| --- | --- | --- |
| `sched` | `k6_sched`, `TWO` 1 | The invariants of issue, renaming and retirement hold with multimedia operations in both pipelines and one that waits for a shared unit |
| `tlb`, `itlb` | `k6_tlb`, `GLOBAL` 1 | A page that was filled as global survives a write to CR3 and nothing else does; INVLPG and other flushes remove it; a hit gives what was filled last |
| `biu` | `k6_biu` | The proof of the K6 with the inputs for loose writes and for EWBE# switched off free |
| `wmb` | `k6_wmb` | One byte, any one: each store to it reaches the memory control once, in order, with its value. A request does not change until it is done. Nothing overtakes the buffer except line fills that cannot have its bytes. No order is reported before it is empty (EWBEC 0). It leaves at most 16 clocks after the last store |

The environment of `wmb` assumes that UWCCR does not change while the buffer holds something. The microcode of WRMSR
waits until no store is on its way, which includes the buffer.
