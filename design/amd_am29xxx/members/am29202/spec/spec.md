# Specification: AMD Am29202 — Low-Cost RISC Microcontroller with IEEE-1284 Parallel Interface

**Status: derived.** Variant of [Am29200](../../am29200/spec/spec.md) (`VARIANT = 2'd2`).

- **First documented**: `1995*` (Pub. # `19716` Rev. A, March 1995; exact launch month unestablished).
- **Hardware profile**: 32-bit instruction/data bus, IEEE Std 1284-1994 peripheral-side parallel port (Compatibility/Nibble/Byte/ECP modes), 12-line PIO, 2-port PIA, 4-bank ROM/DRAM controllers, 2-channel DMA, video serializer/deserializer, and IEEE 1149.1 JTAG (`IDCODE = 32'h0002_9202`).
- **Assumptions**: Inherited from `am29200/spec/spec.md` (`ASSUMPTION-200-01..02`).
