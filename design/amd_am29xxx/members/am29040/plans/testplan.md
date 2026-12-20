# Verification Plan — AMD Am29040

- Stage 1: Multi-seed oracle lockstep (32-bit & 16-bit bus).
- Stage 2: 8 KB I-cache, 16-bit/8-bit bus sizing, `CFG.PRL == 0x80`, JTAG `IDCODE == 0x00029040`.
- Stage 3: 4 KB D-cache miss-fill/hit/write-through coherence + hardware `MULTIPLY`/`MULTM`/`MULTMU` + authentic 1997 G11 boot ROM (453 steps).
- Formal & Synthesis: SBY `bmc`/`prove`/`cover` and Yosys `check -assert`.
