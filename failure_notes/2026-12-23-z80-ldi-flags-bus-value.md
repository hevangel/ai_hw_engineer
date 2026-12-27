# 2026-12-23: Z80, LDI and LDD flags taken from the bus during the write

## What broke

F5 and F3 after `LDI`, `LDD`, `LDIR` and `LDDR` are bits 1 and 3 of A plus the byte
that was moved. The core added A to `bus_rdata_i` in the write cycle, where the
bus holds no read data. ZEXALL failed 4 of 67 groups.

An external review ran ZEXALL to completion and found it
([issue 291](https://github.com/hevangel/ai_hw_engineer/issues/291), finding 2).

## Why the tests passed

- The benches answered with the memory byte at the current address even during a
  write, so in the write cycle the bus carried the old destination byte. In
  `run_instr.sh` source and destination were both empty memory, and zero was the
  right byte by luck.
- ZEXALL was recorded as "not run" and the milestone went ahead without it.

## Fix

- The sum uses the byte that the read cycle returned.
- `run_isa.sh` and `run_corpus.sh` put other data on the bus whenever no read is in
  progress. The LDI and LDD cases fail on the old source. The first operands chosen
  for them did not: the filler byte gave the same two flag bits. Running each new
  test on the old source showed that.
- `run_zex.sh` runs ZEXDOC and ZEXALL to completion, in parallel parts.

## Rule

A bench drives read data only in a read cycle, and garbage otherwise. A new test
for a defect counts only after it has failed on the old source.
