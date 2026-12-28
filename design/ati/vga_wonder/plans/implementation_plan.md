# Implementation plan: ATI VGA Wonder

Issue: [#518](https://github.com/hevangel/ai_hw_engineer/issues/518). Target: the 18800 card with BIOS V3-1.02.

1. Done: 400-line power-up value; bank selection from manual Appendix B.
2. Done: ATI registers and EEPROM interface around [ibm_vga](../../../ibm_vga/README.md).
3. Done: 512 KB banking, packed and 2 bpp scan-out, clock selection outputs, interlace, B4h write protect.
4. Done: CGA and Hercules graphics, bus mouse.
5. Done: ATI DOS utilities. Open: ATI display drivers and Windows, 16-bit bus, comparison with an independent model or a real card.
