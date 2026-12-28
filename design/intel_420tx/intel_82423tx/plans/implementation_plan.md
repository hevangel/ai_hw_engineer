# Implementation plan

1. Done: buffers, the three data paths and parity as a chip of its own, with a
   random testbench, formal checks and synthesis.
2. Done: the processor's data to and from PCI. The
   [82424TX](../../intel_82424tx/) keeps addresses and byte enables and drives
   the host and PCI control pins;
   [`intel_420tx_host`](../../src/intel_420tx_host.sv) joins the two chips. The
   controller still drives what it makes itself: the shutdown message, and all
   ones after an abort.
3. Memory data and the second level cache. The 82424TX's cache controller sits
   behind its memory post buffer, but this chip's posted data goes only to MD,
   so it could never reach the cache SRAMs on HD. The cache has to move in
   front of the buffer: written while the processor drives HD, with evictions
   draining the buffer first. `cdc_l2`, `cdc_mpost` and `cdc_host` change, and
   the coherence proof with them. The processor's reads of the controller's own
   registers also need a way to HD, or the controller keeps driving it.
4. PCI masters' memory data. A read that hits a dirty cache line has no path
   from the SRAMs to AD, so the controller must write the line back first.
