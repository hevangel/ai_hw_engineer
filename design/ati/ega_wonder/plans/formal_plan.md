# Formal plan: ATI EGA Wonder

`formal/ati_egaw_gate.sby`, run by `scripts/run_formal.sh`.

Prove (unbounded; abc pdr where `yosys-abc` exists, else k-induction with smtbmc z3, depth 12):

- the trap FIFO never holds more than six entries; a full FIFO keeps its count;
- NMI rises only after a trapped write and falls only after the 01h bit 0 re-arm pulse; the re-arm empties the FIFO;
- a trapped write stores its value and port code (10h | A3-A0) at the next free entry and increments the count;
- no trap while 00h bit 3 is clear or 01h bit 2 is set (A8);
- only writes to 3B0h-3BFh/3D0h-3DFh can be blocked from the EGA;
- the card drives the data bus only for reads of its two ports;
- index 2Ch reads the entry count minus one.

Cover (smtbmc z3, depth 20): full FIFO, a trapped write into a full FIFO, NMI release, a read at the 3C8h base, all three index snoops non-zero. All five are reached.
