# Final report

## Result

The 5x86 model passes lint, directed and random simulation, bounded formal
checks, synthesis and a Linux 1.2.13 boot in both cache modes. The Intel 486
pipeline regression and its Linux boot still pass.

| Check | Result |
| --- | --- |
| Verilator 5.054 `-Wall` lint | Pass |
| Directed program | Pass |
| Cache random test | Pass: 31408 reads, 17793 writes, 3015 locked pairs, 8413 snoops (209 HITM), 55 write-backs |
| Host comparison | Pass: 200 random programs, and 20 in `run_sim.sh`, four configurations each |
| Bounded formal | Pass at the depths in [the formal plan](../plans/formal_plan.md) |
| Synthesis (Yosys 0.69) | Pass for the 5x86 blocks and top. The pipeline is a black box because Yosys cannot parse it; the cache is synthesized with 4 sets |
| Linux 1.2.13 | Boots write-back and write-through with prediction enabled |

## Bus arbitration (2026-12-27, issue #623)

The model now has a lock output, `mem_lock`. Its cache also answers a snoop while a
transfer waits for the bus. Before, a master that owned the bus could wait for ever.

| Check | Result |
| --- | --- |
| `run_arbitration.sh cx5x86 cx5x86wt` | 28 of 28 runs pass |
| The same with `mem_lock` tied low | 0 of 14 write-back runs pass, with lost counts and undone A, D and Busy updates |
| The same with snoops answered only when idle | 0 of 14 write-back runs pass, all deadlock |
| Cache random test without the copy-back before a locked read | fails with old data |
| Lint, directed program, 200 random programs, bounded formal, synthesis | pass |
| Linux 1.2.13, write-back and write-through | pass, 19,677,184 and 20,283,392 clocks |

The arbitration programs do not reach a locked read of a dirty line. Only the cache
test does. See the [failure note](../../../../failure_notes/2026-12-27-x86-second-bus-master.md).

## Clocks per instruction

On one random program: about 2.8 plain, 2.5 with prediction, 2.3 with
write-back. These are model figures with a simple memory, not silicon figures.

## Defects found and fixed during verification

- Memory XADD and CMPXCHG deadlocked against the write buffer.
- WBINVD retired before its write-back had finished.
- A load bypassing a queued store could starve that store under wait states.
- After a loop-buffer reuse, a fetch already in flight overwrote unread
  instruction bytes. Linux crashed on this; the random comparison also caught it.

## Limits

See "Not modelled" in the [specification](../spec/spec.md). The mispredict
penalty and predictor organisation follow the manufacturer where documented and
stated assumptions elsewhere.
