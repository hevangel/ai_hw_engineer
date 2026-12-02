# Implementation Plan — am29030

1. Reuse `amd_am29000` (`HAS_MMU=1, HAS_BTC=0`) with parameterized `amd_am29030_icache`, `amd_am29030_jtag`, and the unified two-bus sizing bridge in `amd_am29030`.
2. Verify lint, simulation (3-seed oracle lockstep, I-cache hit/miss, 16-bit/8-bit bus sizing, JTAG IDCODE, compiled `sw_benchmark`, authentic 1997 G11 boot ROM), Yosys synthesis (`check -assert`), and SBY `bmc`/`prove`/`cover`.
