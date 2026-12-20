# Verification Plan — AMD Am29200

- Stage 1: 3-seed oracle lockstep.
- Stage 2: `MCU_ID`, 16-bit PIO, Serial loopback, Parallel port, DMA Ch0 TC IRQ, external PIA chip-select, JTAG `IDCODE == 0x00029200`.
- Stage 3: Compiled `sw_benchmark` + authentic 1997 G11 boot ROM (453 steps).
- Formal & Synthesis: SBY `bmc`/`prove`/`cover` and Yosys `check -assert`.
