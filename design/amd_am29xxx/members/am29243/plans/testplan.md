# Verification Plan — am29243

- Stage 1: 3-seed oracle lockstep.
- Stage 2: Variant-specific `MCU_ID`, 16-bit PIO, Serial loopback, Parallel, DMA TC IRQ, PIA CS, Video on/off, JTAG `IDCODE`.
- Stage 3: Cache + HW `MULTIPLY` (29240/243) or `sw_benchmark` (29245) + authentic 1997 G11 boot ROM (453 steps).
- Formal & Synthesis: SBY `bmc`/`prove`/`cover` and Yosys `check -assert`.
