# Verification Plan — am29030

- Stage 1: Multi-seed oracle lockstep (32-bit and 16-bit bus modes).
- Stage 2: I-cache hit/miss/invalidate, `CFG.PRL`, 16-bit & 8-bit narrow bus sizing, JTAG TAP `IDCODE` shift-out.
- Stage 3: Compiled 29K `sw_benchmark` (216 steps) + authentic 1997 G11 boot ROM (453 steps).
- Formal & Synthesis: SBY `bmc`/`prove`/`cover` and Yosys `synth -top amd_am29030 -noabc` + `check -assert`.
