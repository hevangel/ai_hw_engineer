# Implementation plan

1. **Done:** I/O ports, configuration registers, memory decoder.
2. **Done:** Intel486 bus cycles, a DRAM request port and the PCI master.
3. DRAM controller: page mode, interleave, refresh, with a memory model.
4. L2 cache controller and tags.
5. PCI target for masters, posting buffers, and the interface to the 82423TX.
6. A BIOS run on a system with the 82378IB, needing 2, 3 and 5.

Before step 3, look again for order 290467: DRAM and cache timing cannot be
reconstructed from registers.
