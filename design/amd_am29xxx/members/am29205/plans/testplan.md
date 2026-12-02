# Verification Plan — am29205

- Stage 1: 3-seed oracle lockstep.
- Stage 2: Variant-specific `MCU_ID`, PIO width, Parallel/IEEE-1284 mode, Serial loopback, DMA Ch0 TC IRQ, PIA CS, JTAG `IDCODE`.
- Stage 3: Compiled `sw_benchmark` + authentic 1997 G11 boot ROM (453 steps).
- Formal & Synthesis: SBY `bmc`/`prove`/`cover` and Yosys `check -assert`.
