# 82424TX report

`scripts/run_all.sh` passed on 2026-12-26 (Verilator 5.020, SymbiYosys with
Yices and Yosys 0.72).

| Step | Result |
|---|---|
| Lint (`-Wall`; DECLFILENAME, PINCONNECTEMPTY waived) | pass |
| Formal | prove and cover pass |
| Simulation | core 360, processor bus 36938, PCI master 141972, end to end 1695, DRAM controller 24014, PCI target 111230, L2 445589 checks; 0 failures |
| Register and attribute map comparison with 86Box (b9fb279) | 8744 values, 8 explained differences |
| Generic synthesis | 3820 cells; `check` clean, no latches |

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

Yosys 0.72 fails an internal assertion when it re-encodes this design's state
machines, so synthesis runs with `-nofsm` and `check -assert`.

## Limits

- No data sheet for this chip. Register meaning rests on the sources tagged in
  the spec and on its assumptions.
- No cache or DRAM parity; no software has run.
- The cache's organisation and timing are our own (A16-A19). A hit is slower
  than the chip's 2-1-1-1 burst, and the SRAMs are behavioural models.
- A flush walks one line at a time: about 65,000 clocks for 512 KB, during
  which a PCI master may wait long for a cache invalidation.
- The PCI target moves one dword per transaction and posts nothing, so DMA is
  slower than on the real chip set. LOCK# is not honoured.
- The DRAM model and its part limits were written here from recalled 70 ns
  figures, not taken from a vendor model or data sheet.
- The PCI rules are from memory of the specification (A11). The test with the
  82378IB checks the two against each other, but both were written here, so a
  shared misreading would pass.
- The processor bus was checked only against a bus master written for this
  testbench from Intel's description, not against a 486 model.
