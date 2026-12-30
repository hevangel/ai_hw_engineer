# Implementation plan

1. **Done:** I/O ports, configuration registers, memory decoder.
2. **Done:** Intel486 bus cycles, a DRAM request port and the PCI master.
3. **Done:** DRAM controller: page mode, interleave, refresh, with a memory
   model. Timing is our own (A13).
4. **Done:** L2 cache controller (tags, data and dirty bits in external SRAM).
5. **Done:** PCI target for other masters, with L1 snooping.
6. **Done:** posting buffers and bursts: processor to PCI, processor to
   memory, PCI masters to memory. LOCK# remains. The processor's PCI data goes
   through the 82423TX; moving the rest is in
   [its plan](../../intel_82423tx/plans/implementation_plan.md).
7. **Done:** a BIOS self test, and set-up firmware of our own that configures
   the chip set, run in [saturn_486](../../../../system/saturn_486/README.md).
   Third-party firmware that configures it remains.

Order 290467 is still wanted: DRAM and cache timing cannot be reconstructed
from registers.
