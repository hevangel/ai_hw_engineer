# AMD-K5 formal plan

Bounded proofs from reset with Yosys `sat`, run by `scripts/run_formal.sh`.
Every unit also has a cover that must be reachable, so that a proof cannot
pass because its assumptions exclude everything.

| Unit | Properties | Clocks |
| --- | --- | --- |
| `k5_alu` (both variants) | Result and defined flags of every operation and size equal an independent bit-level description | 2 |
| `k5_rs` (2 and 4 entries) | An arbitrary ROP keeps its operands, captures each result once, stays in order and is not lost | 6 |
| `k5_biu` | Bus ownership, strobe rules, inquire sampling window, one completion for each request, locked sequences, write-back addresses, allowed pairs after NA#, order, data turnaround, EWBE#, with an arbitrary core and board | 18 |
| `k5_tap` | Five TMS ones reset the port; at most one test mode; unknown instructions select bypass | 16 |

The bounds cover one complete transaction or occupancy of the station. They
are not unbounded proofs. The reorder buffer, caches and FPU are checked by
simulation only.

Mutations that must be found: ROL carry, SBB carry-in, burst length, EADS#
window, HLDA timing, an unlisted pair, no turnaround clock, ADS# too early after NA#,
a third cycle, a write in spite of EWBE#,  reservation-station tag compare, TAP reset.
