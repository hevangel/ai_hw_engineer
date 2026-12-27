# AMD K5: an interrupt during a misaligned load stopped the processor

## What broke

`design/amd_k5/amd_k5`, found on 2026-12-23. After a change that asked for a
pipeline flush in a new situation, the system program `arch` hung. The cause
was older and did not need that change: an interrupt at the same moment had
the same effect.

## Root cause

A load that crosses a quadword and misses the data cache makes two bus reads.
It starts them only as the oldest instruction, because a read that has begun
cannot be cancelled. `src/k5_rob.sv` stops calling any instruction the oldest
once an interrupt, or another reason to stop, waits at an instruction boundary.
When the request came in the clock after the first read had started, the second
read was refused each time it was tried, and the interrupt waited for the load.

## Why verification did not catch it

- The interrupt programs used aligned data, or data in the cache.
- The random programs with misaligned accesses run without interrupts.
- Doom and Quake ran for hundreds of millions of clocks with timer interrupts
  without meeting the one-clock window.

## Fix and re-verification

An access that has begun keeps its status until it ends. The new program
`k5irq` runs misaligned loads, stores and read-modify-writes on the bus with
interrupts at random times: it hangs in eight of eight bus variations on the
old RTL and passes in all on the new.

## Prevention

- `k5irq` is part of `run_sim.sh`.
- Rule: test interrupts against every kind of access that takes more than one
  bus cycle, with the cache off.
