# Report: Pentium Pro

**State: in progress.** The blocks below work and are tested on their own.
There is no fetch unit or decoder yet, so nothing here runs x86 code, and
these numbers are not yet instruction-level performance.

| Block | Tests |
|---|---|
| Predictor (`p6_bpu`) | Patterns and loops from FOG 3.3, resolved after 2, 8 and 25 clocks |
| Rename, reorder buffer, reservation station (`p6_ooo`) | 9 random runs of 300,000 micro-ops against a sequential model |
| Memory order buffer and data cache (`p6_mob`) | 18 random runs of 200,000 micro-ops, half of them with a second processor that writes the same lines |
| Integer units (`p6_port0`, `p6_port1`) | 1,000,000 vectors taken from a real x86 processor |

`scripts/run_all.sh` repeats them. Every unit is lint-clean with `-Wall` and passes generic synthesis.
Size and clock rate have not been measured.

## What each feature saves

Clocks for the same micro-ops, from `scripts/run_sim.sh`:

| Test | With | Without |
|---|---|---|
| 300 groups of two ALU operations and a load, out of order or in order | 307 | 907 |
| Chain of loads beside unrelated ALU work, out of order or in order | 906 | 1,805 |
| 200 loads from different lines, L2 latency 6, four misses at a time or one | 936 | 2,811 |
| 100 loads from different lines, latency 40, four misses or one | 1,240 | 4,903 |
| 20 misses of 40 clocks among hits and ALU work, four misses or one | 614 | 1,047 |
| 200 stores, each read back at once, with or without forwarding | 1,003 | 1,818 |

Latencies match the specification: ALU 1, multiply 4 (one per clock), load 3. The divide micro-op takes 17, 21 or 37
clocks, which leaves two clocks for the other micro-ops of a DIV to reach Intel's 19, 23 and 39.

## Deliberate errors

All of these were caught in the end: 21 in the engine and predictor, 25 in the memory order buffer, 20 in the integer units.
Errors that escaped at first led to stronger tests or to the removal of logic that did nothing.

## Known limits

- No formal proofs yet.
- Stores and loads in the same cache bank share it, and loads go first (P8): 200 pairs take 364 clocks
  instead of 221 in different banks.
- Everything after step 4 of the [plan](../plans/implementation_plan.md), and the x87 part of step 3, is still to do.
