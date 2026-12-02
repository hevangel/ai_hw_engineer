# Implementation Plan — AMD Am29040

1. Enable `HAS_HW_MUL=1` in `amd_am29000` for direct `MULTIPLY`/`MULTIPLU`/`MULTM`/`MULTMU` execution.
2. Implement 4 KB 2-way synchronous-SRAM D-cache (`amd_am29040_dcache.sv`).
3. Integrate with 8 KB I-cache, JTAG TAP, and two-bus bridge in `amd_am29040.sv` and run full verification.
