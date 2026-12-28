# saturn_486 implementation plan

1. **Done:** the board (`src/saturn_486.sv`): 486, 82424TX, 82378IB.
2. **Done:** ISA, ROM and memory models; the Bochs BIOS self test.
3. **Done:** set-up firmware of our own that configures the chip set (PCI scan,
   DRAM sizing, shadowing, caches, posting, DMA) and checks it.
4. Done: an ATA disk in the testbench, and a FreeDOS boot.
5. Done: a boot stub in front of the BIOS, so the OS runs with the caches on.
