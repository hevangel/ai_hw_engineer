# saturn_486 implementation plan

1. **Done:** the board (`src/saturn_486.sv`): 486, 82424TX, 82378IB.
2. **Done:** ISA, ROM and memory models; the Bochs BIOS self test.
3. Set up the chip set as a board's firmware would (PCI enumeration, DRAM
   sizing, shadowing, L2, posting) and run software under those settings. The
   BIOS used has no PCI support, so this needs other firmware or an option ROM.
4. A disk, and an operating system boot.
