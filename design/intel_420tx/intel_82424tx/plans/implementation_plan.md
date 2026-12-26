# Implementation plan

1. **Done:** I/O ports, configuration registers, memory decoder.
2. **Done:** Intel486 bus cycles, a DRAM request port and the PCI master.
3. **Done:** DRAM controller: page mode, interleave, refresh, with a memory
   model. Timing is our own (A13).
4. **Done:** L2 cache controller (tags, data and dirty bits in external SRAM).
5. **Done:** PCI target for other masters, with L1 snooping.
6. **Done:** posting buffers and bursts: processor to PCI, processor to
   memory, PCI masters to memory. LOCK# and the interface to the 82423TX remain.
7. A BIOS run on a system with the 82378IB, needing 2 to 5 and a 486 model.

Order 290467 is still wanted: DRAM and cache timing cannot be reconstructed
from registers.
