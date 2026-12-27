# Yamaha YMF262 (OPL3) Verification Report

Related canonical issue: `hevangel/ai_engineer#123`.

## Reproduction Command

```sh
sh design/yamaha_ymf262/scripts/run_all.sh
```

## Results Summary

| Gate | Tool & Version | Result | Key Evidence |
|---|---|---|---|
| Lint | Verilator 5.054 (`--lint-only -Wall`) | **PASS** | 0 warnings, 0 errors |
| Simulation | Verilator 5.054 + `tb_ymf262.cpp` | **PASS** | OPL3 Timer 1 (1152 ΦM @ 14.31818 MHz) & OPL2 detection; **1,500/1,500** stereo/4-op/8-waveform/OPL2-fallback samples exact vs `scripts/ymf262_oracle.py` (`stereo_diff=1207`, `opl2_mono=240`) |
| Formal | SymbiYosys + Yices (`bmc`, `prove`, `cover`) | **PASS** | `bmc` (depth 6), k-induction `prove` (depth 4), `cover` (depth 8, all 3 covers reached) |
| Synthesis | Yosys 0.71 (`synth -top yamaha_ymf262`) | **PASS** | 23,634 cells (2 `ym3812_dac_enc` YAC512 DAC submodules), 0 errors |
