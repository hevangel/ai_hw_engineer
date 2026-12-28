# 2026-12-27 - x86: locks, snoops and HOLD with a second bus master

**Design:** `design/i486_reference` (also the 486SX, Am486DX and Cx486DX), `design/intel_80386` (the core of every 386 and 486 class chip here except the 80486DX pipeline), `design/intel_80486dx`, `design/intel_pentium/p5`, `design/intel_80286`.
**Found by:** an external audit, [hevangel/ai_hw_engineer#623](https://github.com/hevangel/ai_hw_engineer/issues/623). Its oracle is the text of Intel's and AMD's manuals.

## What broke

| Finding | Defect | Effect |
| --- | --- | --- |
| 1 | The 486 cache controller ignored a snoop before the last bus cycle of a fill's first word (8 or 16-bit memory) | The CPU read the old data until the line was replaced |
| 2 | A Pentium write-back for a code miss, or for the second page of an operand, ran between a locked read and its write | `LOCK#` went high, and one `LOCK INC` was lost |
| 3 | Accessed, Dirty and Busy updates locked only the write (386, descriptors on the 486 family) or nothing (Pentium) | The CPU undid another processor's change to the entry |
| 4 | The 80286 granted HOLD between the two bytes of a word at an odd address | The CPU read half old, half new data |
| 5 | The 80286 ran the two INTA cycles without the three `Ti` that the 8259A needs | Timing only |
| 7 | A 386 prefetch could run with `LOCK#` low | None on data |

## Why verification missed it

- **No bench had a second master that changed memory.** The benches checked that HOLD, AHOLD and `LOCK#` moved as expected. None of them checked the memory afterwards.
- **The specification hid finding 1.** It said "concurrent with the first transfer". The RTL took a transfer to be a 32-bit word, and Intel's text means one bus cycle.
- **An accepted exception was wrong.** A comment in `p5_biu.sv` described the write-back inside a locked sequence and accepted it. The manual forbids it. The 386 specification promised a locked descriptor update that the RTL did not do.
- **A test held the defect in place.** `native_bus.cpp` required the second INTA cycle to follow at once.
- **The emulator logs could not show finding 3.** QEMU logs one descriptor write and has no `LOCK#`.

## Fix and re-verification

- The audit's fixes are in place, with two changes. An update of an access byte no longer writes the A or B bit when the entry has changed between a segment and a system descriptor. The prefetch queue gives `LOCK#` only to the request that needs it.
- The first fix for finding 7 only stopped new prefetches. The new gate still failed, because a prefetch requested just before the lock ran with `LOCK#` low.
- Results are in the reports of the designs.

## Prevention

- `design/i486_reference/scripts/run_arbitration.sh` runs the audit's programs on 15 models against a second master. It is part of `run_all.sh` of the 8086, 8088, 80286, 80386, 80486DX, i486 reference, Am5x86 and Pentium designs.
- The formal check of the 486 cache controller now forbids installing a line that was snooped at any time since the fill began. It fails on the old RTL.
- **Rule:** a processor with bus arbitration needs a test in which another master changes the same memory, and the test checks the memory.
- **Rule:** a comment that accepts a departure from the manual is an open defect. List it with its effect.

## Findings 6, 8, 9 and 10

These were first left open and were fixed the same day.

| Finding | Defect | Fix |
| --- | --- | --- |
| 6 | The 80486DX pipeline had no `LOCK#` | `mem_lock`. Locked reads go to the bus, locked writes are not posted, and no fetch comes between them |
| 8 | The 386DX made HOLD wait for both cycles of a misaligned transfer | HOLD is granted between them, but not inside a locked or BS16# pair |
| 9 | The Pentium did not acknowledge HOLD while BOFF# was low | HLDA does not depend on BOFF# |
| 10 | A Pentium snoop that hit a line already being written back caused a second write-back | The running write-back serves the snoop |

- **Finding 3 was in the 80486DX pipeline too.** With the new locks disabled, the CPU undid about 1000 page-table and 540 descriptor updates in a run. The first pass had only noted the missing pin.
- **Finding 8 does not apply to the 386SX.** Its datasheet says that HOLD waits for the end of the whole transfer. The DX manual (231732-005 sec. 3.6) says the opposite for the DX.
- **HOLD on the Pentium also waited for a locked instruction that had not started its first locked cycle.** A system that kept BOFF# low until HLDA would have stopped for ever.
- **A formal harness hid finding 8.** It assumed that HOLD is never high during a transfer.
- **The Cyrix 5x86 had no `LOCK#` either.** It uses the 80486DX pipeline with its own cache. Its cache also answered snoops only when idle, so a master that owned the bus could wait for ever. Both are fixed. No bench had snooped while a transfer was waiting.
- **Rule:** when a finding names one member of a family, check the others for it, and check each one's own manual before changing it.

## Finding 3 on the 80286 (2026-12-28)

- **No descriptor update had `LOCK#`.** Against the second master, the CPU undid about 1490 Accessed and 1600 Busy updates in a run. IRET was the worst case: it read the outgoing access byte before the 14-word save and wrote it back after it.
- **A processor-extension word had no lock either.** HOLD came between its two halves about 1000 times in a run.
- **Fix:** each read, check and write is one locked group. IRET and JMP read the byte again just before they clear Busy. Removing any one of eight locks makes the new cases fail.
- **An 80286 test had to change.** It required `LOCK#` to stay high after a LOCK prefix that raises #GP. It now allows the locked gate and descriptor reads of that exception.

## Left open

- P and the type of a descriptor are not checked again after the locked read.
- On the 80286, HOLD can come between the INTA cycles and the gate read. Intel's table 3-5 locks them together. The data does not change.
