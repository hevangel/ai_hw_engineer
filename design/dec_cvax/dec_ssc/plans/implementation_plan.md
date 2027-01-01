# DEC SSC Implementation Plan

1. Define shared register offset and mask constants in `src/dec_ssc_pkg.sv`.
2. Implement `src/dec_ssc.sv` with parameterized `NVRAM_WORDS` (default 256 = 1 KB), relocatable `SSCBR`, `SSCCR`, `CDAL_BTO`, `LED`, dual programmable timers, `AD0`/`AD1` comparators, byte-enabled NVRAM, and console UART / `TODR` sideband port.
3. Verify with Verilator `-Wall`, SymbiYosys `read_slang` (`NVRAM_WORDS=8`), host SIMH `/usr/bin/vax` V3.8-1 differential comparison, and Yosys 0.71 `read_slang` synthesis (full 256×32 NVRAM).
