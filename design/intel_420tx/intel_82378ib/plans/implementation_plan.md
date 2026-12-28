# Implementation plan

1. **Done:** configuration space, memory and I/O decode, arbiter, BIOS timer.
2. **Done:** PCI target (configuration, I/O, subtractive decode, interrupt
   acknowledge) with the repository's 8259, 8254 and 8237, the page registers,
   ports 61h, 70h, 92h and F0h, NMI logic.
3. **Done:** ISA bus cycles and clock, refresh, DMA data movement and the PCI
   master for DMA.
3b. **Done:** ISA masters, the line and posted write buffers, scatter/gather
   DMA, the extended DMA modes, parity, the flush handshake and UBUSOE#.
3c. **Done:** PCI arbitration (masking, retry timer, lock, strap, parking,
   guaranteed access time), ISA arbitration and preemption, counting by
   bytes, the rest of ISA master support and the encoded chip selects.
4. Register comparison with 86Box's SIO model, and a boot with the 82424TX and
   82423TX once their register documentation or an accepted substitute exists.
