# AMD K5: instructions ran from a line that a retired store was about to change

## What broke

`design/amd_k5/amd_k5`, found on 2026-12-23 by a new program for self-modifying
code, `k5smc`, written because the coverage report showed that the flush after
a store into code was hardly ever used. A subroutine whose constant had just
been changed by a store added the old constant.

## Root cause

A store retires into the four-entry store buffer and reaches the caches and the
bus later. Only then did `src/k5_mem.sv` compare its address with the
instruction cache and the prefetch lines, invalidate them and ask
`src/k5_rob.sv` for a flush. A flush removes instructions that have not retired.
With other stores ahead in the buffer, the call into the changed line, and the
old instructions there, had already retired.

The manuals rule that out. The data sheet (18522F, sec. 8.4) says that such a
store flushes the pipeline and guarantees exact execution of cacheable
self-modifying code; the Technical Reference Manual (18524C, p. 2-23) lets an
instruction cache miss search the store buffer as well.

## Why verification did not catch it

- The system program `cache` changes code once, with an empty store buffer.
- Unicorn lockstep programs do not write their own code.
- The specification recorded "seen after the next jump, or earlier" as an
  assumption (A22) but no test measured it.
- The first version of `k5smc` failed on the committed RTL and passed after an
  unrelated change to the bus interface made writes finish sooner. Without a
  look at the mechanism that would have counted as a fix.

## Fix and re-verification

The lines of a store are compared with the instruction cache, the prefetch
lines and the line being fetched when the store retires. On a match retirement
stops after that instruction, the store buffer empties, and everything younger
is discarded. A line that a retired store wants is not fetched before the store
is done.

Forty more seeds of `k5smc` with inquire cycles then found that this was not
enough: a line can leave the caches while its instructions are still under way.

- An inquire cycle with INV that hit code invalidated the line without the
  pipeline flush that the same section of the data sheet asks for. It flushes now.
- A replaced line was forgotten. `src/k5_gone.sv` remembers such lines until 60
  more instructions have retired.

The first version of that table had eight entries and matched every store once it
overflowed. In BIOS code, where each line leaves the prefetch buffer at once, 89%
of the stores then restarted the pipeline, and Doom needed 286 instead of 262
million clocks. All tests passed: only the clock count of the Doom run showed it.
Repeated lines now share an entry, there are 16, and a restart empties the table.

`k5smc` now also puts one to three other stores before the changing one. With
only the new check removed it fails in all eight bus variations tried (3 to 9
of 23 checks); with it, it passes in all of them. Its `smc.evict` checks fail in all eight
variations without `k5_gone`, and `dma.new` in `k5dma` fails in seven of eight
without the flush after an inquire cycle.

## Prevention

- `k5smc` and `k5dma` (code changed by another bus master while its line is
  fetched) are part of `run_sim.sh`.
- Rule: compare the clock count of a long run before and after a change that
  may only add a precaution.
- Rule: when a new test passes after a change that was not aimed at its defect,
  find out why before counting it, and strengthen the test until it fails on
  the new timing without the fix.
