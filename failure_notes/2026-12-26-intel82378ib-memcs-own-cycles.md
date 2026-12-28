# 82378IB: no MEMCS# for its own DMA cycles, and MEMCS# held too long

## What broke

`memcs_n` was asserted for the whole of a memory transaction, and only for
other masters' transactions. The data book has the SIO decode MEMCS# from the
PCI address and assert it for one PCI clock, the one after the address phase
(5.5, figure 5-49). A host bridge answers a memory cycle only when it sees
MEMCS#, so the SIO's own ISA DMA cycles would never have reached main memory.

Found while building the PCI target of the 82424TX, which waits for MEMCS#.
The data book does not say in words that the SIO's own master cycles assert it;
that they do follows from DMA having to reach main memory through a bridge that
responds to nothing else (ASSUMPTION A10 in the 82424TX specification).

## Root cause

The signal was derived from the SIO's PCI target state, which ignores the
chip's own cycles. The pin test drove only an external master and asked whether
MEMCS# was seen at all, not when or for how long. The DMA tests used a memory
model that claimed cycles without MEMCS#.

## Fix

The target latches every address phase; MEMCS# is decoded in the one clock that
follows it. The pin test checks the clock and the width, the target's proof
checks the width, and the test of the 82378IB with the 82424TX runs DMA to
DRAM, which works only if MEMCS# is right.

## Prevention

A sideband signal that another chip depends on is tested with that chip, or
with a model that does nothing without it.
