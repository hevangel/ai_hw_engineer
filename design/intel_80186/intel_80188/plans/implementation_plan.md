# Intel 80188 Implementation Plan

Reference specification: [spec/spec.md](../spec/spec.md) and shared member [intel_80186/spec/spec.md](../../intel_80186/spec/spec.md).

1. **No RTL duplication:** Reuse `intel_80186_pkg.sv`, `intel_80186_alu.sv`, `intel_80186_shift.sv`, `intel_80186_muldiv.sv`, `intel_80186_eu.sv`, `intel_80186_clkgen.sv`, `intel_80186_cs.sv`, `intel_80186_timers.sv`, `intel_80186_dma.sv` (`BUS_16BIT=0`), `intel_80186_pic.sv`, and `intel_80186_pcb.sv` by relative file reference (`../../intel_80186/src/`).
2. **`src/intel_80188_biu.sv`:** Implement 8-bit multiplexed `AD7:0` + non-multiplexed `A15:8` BIU with 4-byte prefetch queue, 1-byte fetch threshold (`count <= 3`), `S7 = 1`, `S6` DMA tag, 2-cycle word split (with atomic internal PCB read side-effect / write commit), inter-byte `HOLD`/`DMA` atomicity, and `QSMD` / `INTA0–1#`.
3. **`src/intel_80188_chip.sv`:** Wire shared EU and peripherals (`dma` parameterized `BUS_16BIT=0`) to `intel_80188_biu` on the 80188 native pin interface.
4. **Verification & Synthesis:** Run strict Verilator lint, SymbiYosys `intel_80188_biu` formal (`bmc`, `prove`, `cover`), Xezim UVM, 80188 peripheral & 8-bit bus C++ regressions, MS-DOS 1.25 `DEBUG.COM` + 80186/80188 embedded self-test ROM on native 80188 pins, and Yosys synthesis.
