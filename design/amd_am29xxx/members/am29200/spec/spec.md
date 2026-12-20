# Specification: AMD Am29200 — 32-Bit RISC Microcontroller

**Status: derived.** Derived from *Am29200 and Am29205 RISC Microcontrollers Data Sheet* (Pub. # `16361` Rev. C) and *Evaluating and Programming the 29K RISC Family* (1995).

## 1. Device Identity

- **First documented**: `1992*` (Pub. # `16361` Rev. C; exact launch month unestablished from sources on hand).
- **Core**: 32-bit Am29000-derived core (`HAS_MMU=0, HAS_BTC=0`), 16/20 MHz (8 MIPS at 16 MHz), 192 GPRs, 304-MB address space.
- **On-chip peripherals (`src/amd_am29200_periph.sv`)**: 4-bank ROM controller (`rom_cs_n_o[3:0]`), 4-bank DRAM controller (`ras_n_o`/`cas_n_o`), 6-port PIA (`pia_cs_n_o[5:0]`), 2-channel DMA, 16-line PIO, Centronics parallel port, serial port, video serializer/deserializer, interrupt controller, timer, IEEE 1149.1 JTAG (`IDCODE = 32'h0002_9200`).

## 2. Assumption Ledger

- **ASSUMPTION-200-01**: Internal peripheral registers map to I/O space (`DREQT == 2'b01`) at `0x8000_0000..0x8000_00FF`.
- **ASSUMPTION-200-02**: ROM/DRAM/PIA chip-selects decode active external accesses combinationally from address/space.
