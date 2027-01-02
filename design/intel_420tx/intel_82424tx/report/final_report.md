# 82424TX report

`scripts/run_all.sh` passed on 2026-12-26 (Verilator 5.020, SymbiYosys with
Yices and Yosys 0.72).

## 2026-12-29: BOFF#

A line written back for a PCI master now takes a writing processor off the bus
(spec, Backing the processor off; assumption A23).

Lint, synthesis (7276 cells) and the formal blocks of both chips pass.
Simulation: core 360, processor bus 281902 with 2051 back-offs, PCI master
145918, end to end 16890 with 27 back-offs, DRAM controller 24014, PCI target
790617, L2 5578772, CPU to PCI buffer 430406, arbiter, cache and memory buffer
904975 checks; 0 failures. In saturn_486 the set-up firmware, which now keeps
writing while a DMA reads its dirty lines, passes with BOFF# low for 148 and
146 clocks in its two runs and no clock with both driving HD; with the
processor's BOFF# input cut it fails, both driving HD for 32 clocks. The BIOS
self test and the cached FreeDOS boot pass; neither runs DMA, so neither raises
BOFF#.

Injected bugs caught: no BOFF#, no lead clock, a DRAM request or a register
access while backed off, BRDY# while backed off, and decode without the rerun.
One is not caught: the CPU to PCI buffer taking data while backed off. It
could only do so if the buffer were full at BOFF# and drained before the
rerun, which it cannot while the PCI master owns the bus.

Not covered: parity on HD and MD.

## 2026-12-28: all data through the 82423TX

The controller has no memory or cache data pins. The 82423TX holds posted
write data, DRAM read data and PCI masters' data; the cache SRAMs sit on HD
(spec, The 82423TX).

Lint, synthesis (7243 cells; the 82423TX 2855) and the formal blocks of both
chips pass. The cache coherence and posting buffer proofs now model HD and the
82423TX's buffer outside the block. Simulation: core 360, processor bus 36938,
PCI master 145918, end to end 1713, DRAM controller 24014, PCI target 790617,
L2 5578233, CPU to PCI buffer 430406, arbiter, cache and memory buffer 905072
checks, and the 82423TX 2000000 clocks; 0 failures. In saturn_486 the set-up
firmware, BIOS self test and cached FreeDOS boot pass.

Seven injected bugs are each caught: an unposted write's data not taken, a PCI
post during a line written back, a request starting while a hit's data is
held, an empty dword buffered for a PCI master, its data taken as the
processor's, a line fill taken from the PCI read register, and a PCI write
buffered only on TRDY#.

Not covered: BOFF# for a line written back while the processor drives HD
(A23), and parity on HD and MD.

## 2026-12-28: cache in front of the memory posting buffer

The path to DRAM is now arbiter, second level cache, posting buffer, DRAM
controller; before, the buffer sat ahead of the arbiter and the cache behind it.
PCI masters no longer read or write the SRAMs (spec A18).

Lint and the seven formal blocks pass, the cache's coherence proof with the new
PCI behaviour among them. Simulation: core 360, processor bus 36938, PCI master
145918, end to end 1713, DRAM controller 24014, PCI target 790617, L2 459911,
CPU to PCI buffer 428970, and the arbiter, cache and memory buffer together
940061 checks (a new testbench: 784 posted writes, 420 reads around them, 21602
PCI accesses); 0 failures. Synthesis passes (8886 cells). In saturn_486 the
set-up firmware, BIOS self test and cached FreeDOS boot pass.

Seven injected bugs are each caught: no write back for a PCI master, no
invalidation on its write, a line fill after writing back for it, its write
posted, a read passing a queued write to its own line, no hold while its data is
not in memory, and its write reaching the SRAMs.

## 2026-12-28: processor to PCI data through the 82423TX

Lint, synthesis (9140 cells for this chip alone, without its PCI data
registers), its seven formal blocks and the 82423TX's two pass. Simulation: core
360, processor bus 36938 (with the 82423TX driving PCI read data), PCI master
145918, end to end 1713, DRAM controller 24014, PCI target 790617, L2 445589,
CPU to PCI buffer with the 82423TX 428970, and with the 82378IB 535408 checks;
0 failures.

Six injected bugs are each caught: no drop after an abort, a direct write
pushed every clock, the special cycle pushed, parity ignoring PCIDP, stale data
on an aborted read, and PW/R# inverted. The special cycle one was first missed;
a directed test was added. During the change the tests also found the parity
of the drop clock missing.

The 86Box comparison was not rerun: it covers the registers, which did not
change.

## Earlier results

| Step | Result |
|---|---|
| Lint (`-Wall`; DECLFILENAME, PINCONNECTEMPTY waived) | pass |
| Formal | prove and cover pass |
| Simulation | core 360, processor bus 36938, PCI master 141972, end to end 2333, DRAM controller 24014, PCI target 790617, L2 445589, CPU to PCI buffer 428871, CPU to memory buffer 535408 checks; 0 failures |
| Register and attribute map comparison with 86Box (b9fb279) | 8744 values, 8 explained differences |
| Generic synthesis | 9909 cells; `check` clean, no latches |

Deliberate bugs, all caught: an off-by-one row boundary, a lock that leaves
SMRAM open, swapped read and write enables, IDSEL one bit low, and (by formal)
a lock that is ignored; on the bus, a line fill that keeps the CPU's byte
enables, no burst continuation, both interrupt acknowledges forwarded, a
shutdown counted as a master abort, and a dword write reaching CSE; on PCI,
an early DEVSEL# time-out, a retry reported as done, odd parity and a missed
target abort; in the DRAM controller, a page hit that ignores the row address,
a short refresh pulse, too rare a refresh, an ignored bank bit and swapped row
address bits. Removing the precharge wait was not caught: the state sequence
already gives two clocks, so the counter was removed.

A first version of the properties read internal signals through hierarchical
names, which Yosys turns into one-bit wires. It failed, so nothing passed
falsely; the properties now sit in the core under `FORMAL`.

In the PCI target and snoop logic, also all caught: MEMCS# looked for in one
clock only, the CDC's own cycles claimed, a write not invalidated, byte enables
ignored, bursts not disconnected, one side starving or losing its DRAM grant,
no snoop while waiting for PCI, a missing EADS#, the address driven a clock
early, and a burst address taken while floating. Going straight to idle after a
transaction instead of through a turn-off wait behaves the same, so was not a
defect.

Building the target showed that the 82378IB gave no MEMCS# for its own DMA
cycles ([failure note](../../../../failure_notes/2026-12-26-intel82378ib-memcs-own-cycles.md)).

In the cache, also all caught: a hit without the valid bit, PCI writes marking
lines dirty or skipping the SRAM, write hits that do not set dirty, no
write-back, SMRAM or addresses beyond the tags cached, every entry written
valid, the hit timing bit ignored, a flush that skips lines, allocation on
uncached reads, PCI accesses treated as the processor's, and a flush cycle
answered without flushing.

In the buffers, all caught: a PCI burst that ignores STOP# or ends without it,
a latency timer ignored, pushes past four, a wrong queue tail, read around
write ignoring the line, a master let in ahead of posted writes, a target burst
past the line or without linear order, read data taken while the buffer is
full, TRDY# withdrawn by an early drain, the buffer hidden from the rest of the
chip, and processor cycles not held for it. Two other mutations of the PCI
master behave the same as the original against any target that keeps the bus
rules.

Formal found two defects before they were committed: the master would burst a
read if asked, and the target read 54h bit 0 during a transaction, so a
processor write to it could withdraw TRDY#.

Yosys 0.72 fails an internal assertion when it re-encodes this design's state
machines, so synthesis runs with `-nofsm` and `check -assert`.

## Limits

- No data sheet for this chip. Register meaning rests on the sources tagged in
  the spec and on its assumptions.
- No cache or DRAM parity. In
  [saturn_486](../../../../system/saturn_486/report/final_report.md) a BIOS self
  test runs with the reset settings, and only firmware written here runs with
  the caches and posting on.
- The cache's organisation and timing are our own (A16-A19). A hit is slower
  than the chip's 2-1-1-1 burst, and the SRAMs are behavioural models.
- A flush walks one line at a time: about 65,000 clocks for 512 KB, during
  which a PCI master may wait long for a cache invalidation.
- PCI reads fetch one dword at a time from DRAM; a burst waits for each.
  LOCK# is not honoured.
- The posting buffers' depths and ordering rules are this design's (A20-A22);
  there is no proof of the CPU to PCI buffer, and no timing was compared with
  the chip.
- The DRAM model and its part limits were written here from recalled 70 ns
  figures, not taken from a vendor model or data sheet.
- The PCI rules are from memory of the specification (A11). The test with the
  82378IB checks the two against each other, but both were written here, so a
  shared misreading would pass.
- The processor bus was checked only against a bus master written for this
  testbench from Intel's description, not against a 486 model.
