# AMD Am29540 Testplan

| Gate | Tool | Scope & Pass Criterion |
| --- | --- | --- |
| Transcription & FFT equivalence guard | `python3 scripts/generate_oracle.py --check-table` | Verify R2 DIF/DIT (all 4 in-place + 2 non-in-place), R4 DIF/DIT (all 4 in-place + 2 non-in-place), RVI Bergland forward & inverse (`N=4,8,16,32,64`), and `CONST1.S` Hann shading error `< 1e-12`. |
| RTL Lint | `verilator --lint-only -Wall --top-module amd_am29540` | Zero errors, zero warnings. |
| Formal Verification | `sby -f formal/amd_am29540.sby` (`bmc`, `prove`, `cover`, `smtbmc z3`) | Assert RESET/RESET_LOAD initialization, HOLD state preservation, OE polarity, offset isolation on `AS=8..11`, R2 `A15=0` on `CONST1`, `FFT_COMP => IT_COMP`, `KNZ/KZ` muxing, and non-vacuous `cover` traces across R2/R4/RVI. |
| Lockstep & Functional DFT Simulation | Verilator (`tb_top.sv` + `tb_am29540_driver.cpp`) | 100% pin-exact comparison across directed & randomized `TL=0..15`, latches, offsets, `AS=0..15`, plus **end-to-end complex & real FFT computation driven directly by RTL `a_o`, `it_comp_o`, `fft_comp_o`, `even_odd_o`** verified against exact complex DFT (`failures == 0`). |
| Synthesis | `yosys` (`synth -top amd_am29540; check -assert; stat`) | Clean hierarchy, synthesis, and netlist check with zero unresolved combinational loops or errors. |
