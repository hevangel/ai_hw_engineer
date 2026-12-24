# Final report

## Result

The 5x86 model passes lint, directed and random simulation, bounded formal
checks, synthesis and a Linux 1.2.13 boot in both cache modes. The Intel 486
pipeline regression and its Linux boot still pass.

| Check | Result |
| --- | --- |
| Verilator 5.054 `-Wall` lint | Pass |
| Directed program | Pass |
| Cache random test | Pass: 29955 reads, 22157 writes, 5433 snoops (146 HITM), 61 write-backs |
| Host comparison | Pass: 200 random programs, and 20 in `run_sim.sh`, four configurations each |
| Bounded formal | Pass at the depths in [the formal plan](../plans/formal_plan.md) |
| Synthesis (Yosys 0.69) | Pass for the 5x86 blocks and top. The pipeline is a black box because Yosys cannot parse it; the cache is synthesized with 4 sets |
| Linux 1.2.13 | Boots write-back and write-through with prediction enabled |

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
