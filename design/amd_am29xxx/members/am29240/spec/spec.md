# Specification: AMD Am29240 — Enhanced High-Performance RISC Microcontroller

**Status: derived.** Derived from *Am29240EH, Am29245EH, and Am29243EH Data Sheet* (Pub. # `20068` Rev. A, May 1997) and *Evaluating and Programming the 29K RISC Family* (1995).

- **First documented**: `1994*` (cited in 1995 *29K Programmer's Manual*; EH datasheet Pub. # `20068` Rev. A, May 1997; exact launch month unestablished).
- **Hardware profile (`VARIANT = 2'd0`)**: 4-KB I-cache, 2-KB D-cache, single-cycle 32×32 hardware multiplier, MMU/TLB, 4-channel DMA, 16-line PIO, 4-bank ROM/DRAM, 6-port PIA, parallel/serial, video serializer/deserializer, JTAG (`IDCODE = 32'h0002_9240`).
- **Assumptions**: `ASSUMPTION-240-01..02` (single synchronous clk, I/O peripheral register window at `0x8000_00xx`, shared verified SRAM cache blocks).
