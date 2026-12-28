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
4. Memory data through this chip: the controller's cache and posting blocks
   keep only addresses; the cache SRAMs' data sits on HD; the DRAM controller
   loses its data pins. The processor's reads of the controller's own
   registers also need a way to HD, or the controller keeps driving it.
5. PCI masters' memory data through this chip's two PCI-side buffers.
