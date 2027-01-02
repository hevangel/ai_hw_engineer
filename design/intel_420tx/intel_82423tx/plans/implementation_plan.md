# Implementation plan

1. Done: buffers, the three data paths and parity as a chip of its own, with a
   random testbench, formal checks and synthesis.
2. Done: the processor's data to and from PCI. The
   [82424TX](../../intel_82424tx/) keeps addresses and byte enables and drives
   the host and PCI control pins;
   [`intel_420tx_host`](../../src/intel_420tx_host.sv) joins the two chips. The
   controller still drives what it makes itself: the shutdown message, and all
   ones after an abort.
3. Done: the cache moved in front of the memory post buffer, and PCI masters
   no longer take data from or put it into the cache SRAMs, so no transfer now
   needs a path this chip lacks.
4. Done: memory data through this chip. The controller's cache, posting and
   DRAM blocks keep only addresses, the cache SRAMs sit on HD, and PCI masters'
   data goes through the two PCI-side buffers.
5. Done in the controller: BOFF# for a line written back during a processor
   write (controller spec, Backing the processor off).
6. Left: byte parity on MD and HD, which the chip set leaves to this part.
