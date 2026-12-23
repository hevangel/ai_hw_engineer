# AMD K5: a locked operand in two cache lines was not atomic and could stop the processor

## What broke

`design/amd_k5/amd_k5`, found on 2026-12-23 by a new rule of the bus monitor.
A locked instruction whose operand crossed a cache line could write back the
second line between its locked reads and writes, without LOCK#. If the second
part caused a page fault, or if the upper half of a CMPXCHG8B operand lay beyond
the segment limit, the locked sequence never ended: instruction fetches waited
for it and the processor stopped.

## Root cause

`src/k5_lsu.sv` handled the two parts one after the other. Each was translated,
thrown out of the cache and read before the second was looked at. AMD's manual
(18524C p. 5-73 and 5-93) says that cached locations are written back and
invalidated before the locked operation, and that only the writeback of an
inquire cycle can come between its cycles.

## Why verification did not catch it

- The bus monitor checked each locked cycle but not what ran between them.
- The random programs contain misaligned locked instructions, and 36 of 64 runs
  showed the writeback on the bus. The registers and memory were right, so they passed.
- Page faults were tested with locked and with misaligned instructions, never both.

## Fix and re-verification

Both lines are translated, checked and thrown out of the cache before the first
locked read, and the first read of CMPXCHG8B checks the limit for all eight bytes.
The table of 4-Mbyte pages no longer replaces the entry it filled last, so both
translations stay. The new program `k5lock` makes 280 checks; it hangs on the old
RTL, and four faults put into the fix are all found.

## Prevention

- The bus monitor reports any unlocked cycle, except the writeback of an inquire
  cycle, between a locked read and its write, in every test.
- `k5lock` is part of `run_sim.sh`.
- Rule: a sequence that may not be interrupted must finish all checks that can
  fault before its first bus cycle.
