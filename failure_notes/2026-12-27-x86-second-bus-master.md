# 2026-12-27 - x86: locks, snoops and HOLD with a second bus master

**Design:** `design/i486_reference` (also the 486SX, Am486DX and Cx486DX), `design/intel_80386` (the core of every 386 and 486 class chip here except the 80486DX pipeline), `design/intel_pentium/p5`, `design/intel_80286`.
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

- `design/i486_reference/scripts/run_arbitration.sh` runs the audit's programs on 12 models against a second master. It is part of `run_all.sh` of the 8086, 8088, 80286, 80386, i486 reference, Am5x86 and Pentium designs.
- The formal check of the 486 cache controller now forbids installing a line that was snooped at any time since the fill began. It fails on the old RTL.
- **Rule:** a processor with bus arbitration needs a test in which another master changes the same memory, and the test checks the memory.
- **Rule:** a comment that accepts a departure from the manual is an open defect. List it with its effect.

## Left open

- **6:** the 80486DX pipeline has no `LOCK#`, so its locked instructions are not atomic on a shared bus.
- **8:** the 386 makes HOLD wait for both halves of a misaligned transfer. The real chip does not. This is safe, but slower for the other master.
- **9:** the Pentium does not acknowledge HOLD while BOFF# is active.
- **10:** a Pentium snoop that hits a line already being written back causes a second write-back. The data is correct.
- P and the type of a descriptor are not checked again after the locked read.
- 80286 descriptor updates and processor-extension transfers have no lock.
