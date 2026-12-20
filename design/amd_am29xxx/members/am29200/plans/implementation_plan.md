# Implementation Plan — AMD Am29200

1. Implement parameterized `amd_am29200_periph.sv` and `amd_am29200.sv` wrapping `amd_am29000` (`HAS_MMU=0, HAS_BTC=0, IS_TWO_BUS=1`) + JTAG TAP.
2. Verify lint, 3-stage sim (oracle lockstep, peripherals/chip-selects/DMA/JTAG, compiled `sw_benchmark` + 1997 G11 boot ROM), Yosys synth, and SBY formal.
