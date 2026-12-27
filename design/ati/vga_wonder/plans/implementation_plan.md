# Implementation plan: ATI VGA Wonder

Issue: [#518](https://github.com/hevangel/ai_hw_engineer/issues/518). Target: the 18800 card with BIOS V3-1.02.

1. Close spec gap 1 (400-line text) and trace bank switching by running the ROM's write-pixel functions.
2. RTL: ATI register block at 1CEh/1CFh and EEPROM interface around [ibm_vga](../../../ibm_vga/README.md), with 512 KB banking and packed 256-colour modes.
3. Extended timing: ATI clock select, horizontal doubling, interlace.
4. Emulation modes (CGA, Hercules), then the bus mouse if a board with it is identified.
