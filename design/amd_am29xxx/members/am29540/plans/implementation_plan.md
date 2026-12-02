# AMD Am29540 Implementation Plan

1. **Architecture (`src/amd_am29540.sv`)**:
   - Single-file IEEE 1800-2017 SystemVerilog `amd_am29540` with authentic 40-pin interface (`cp_i`, `i1_i`, `i0_i`, `tl_i`, `tsel_n_i`, `tstrb_n_i`, `radix4_n2_i`, `psd_n_i`, `dit_ndif_i`, `sel_n_i`, `strb_n_i`, `as_i`, `oe_i`, `a_i`, `a_o`, `a_oe_o`, `it_comp_o`, `fft_comp_o`, `even_odd_o`).
   - Level-sensitive `always_latch` for `tl_q[3:0]` (`!tsel_n_i && !tstrb_n_i`) and `{radix4_q, psd_q, dit_q}` (`!sel_n_i && !strb_n_i`).
   - Synchronous `always_ff @(posedge cp_i)` for `col_q[3:0]`, `row_q[14:0]`, `offset_q[15:0]`, and `rvi_sticky_q` under `{i1_i, i0_i}` (`HOLD`, `RESET`, `RESET/LOAD`, `COUNT`).
   - Combinational address generators for:
     - `ADR1..4` (`AS=0..3`) bit/2-bit insertion (`PSD` forward/reverse).
     - `ALT.ADR1..4` (`AS=4..7`) Stockham/Pease partner `{q, row}`.
     - `CONST1..3` (`AS=8..10`) for all 4 R2 modes, all 4 R4 modes (`1x, 2x, 3x`), and Bergland RVI `table31_hw`.
     - `CONST1.S` (`AS=11`) inverted shading address `{const1[15], ~const1[14:0]}`.
     - `RVI.ADR1..4` (`AS=12..15`) Bergland forward DIT & inverse DIF addresses + `KNZ/KZ`.
   - Offset upper-bit masking `[15:eff_m]` applied strictly to data modes (`AS=0..7, 12..15`) and suppressed on constant/shading modes (`AS=8..11`).
2. **Verification Infrastructure**:
   - `scripts/generate_oracle.py`: `--check-table` verifies exact mathematical equivalence across R2/R4 in-place & non-in-place DFT (`N=4..64`), RVI forward/inverse Bergland FFT round-trip, and Hann shading windowing (`Am29528/29` cosine table check); vector generator produces comprehensive directed + random lockstep vectors covering latches, `RESET/LOAD` offset masking, `HOLD`, all `AS=0..15`, R2/R4/RVI, and all flags.
   - `formal/amd_am29540_props.sv` + `formal/amd_am29540.sby`: bounded model check, induction proof, and non-vacuous cover properties (`a_oe_o`, `RESET`/`RESET_LOAD`, `CONST` offset suppression, `IT_COMP`/`FFT_COMP`, `KNZ/KZ`, R2 & R4 non-trivial states).
   - `tb/tb_top.sv` + `tb/tb_am29540_driver.cpp`: Verilator C++ lockstep + full FFT execution check driving in-place, non-in-place, R4, and RVI transforms directly off RTL addresses `a_o` and comparing against exact DFT.
   - `scripts/run_synth.sh` + `scripts/run_all.sh`: full lint, formal, simulation, and Yosys synthesis gates inside `ai-hw-engineer:latest`.
