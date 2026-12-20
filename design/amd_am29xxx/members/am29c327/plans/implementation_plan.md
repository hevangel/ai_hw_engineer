# Am29C327 implementation plan

1. **Shared 64-bit FP/Integer package & combinational ALU (`src/amd_am29c327_pkg.sv`, `src/amd_am29c327_alu.sv`)**:
   - Port the exact-fixed-point IEEE 754 / DEC F, D, G / IBM S/370 / 64-bit integer ALU architecture from the verified `am29027_alu.sv` core, optimizing the add alignment window from `AW = 3200` to `AW = 256` (mathematically equivalent because exponents differing by >137 only fold into the sticky bit, while cutting synthesis/AST size by ~12× so Yosys `synth` completes quickly) and adjusting `flag_row()` to match `Am29C327 Table 6` (p. `4-163`) verbatim.
   - Support split pipeline evaluation (`stage` / MAC split `mul -> stage1 -> add(+T_next) -> stage2 -> norm`) or full exact result pipelining: notice that because `MAC` only needs `(P*Q)` product before adding `T_next` at Stage 2, the ALU cleanly supports both flow-through (`t_ov_valid=0`) and Stage-2 MAC `T` override (`t_ov_valid=1`, `t_ov_word`, `t_ov_prec`) for Single- and Double-Pipelined modes!
2. **Top-level chip wrapper (`src/amd_am29c327.sv`)**:
   - Pin interface matching `BD007610` (`clk_i`, `r_i`, `s_i`, `sdr_i`, `sds_i`, `enr_n_i`, `ens_n_i`, `psel_i`, `qsel_i`, `tsel_i`, `rm_i`, `instr_i`, `sdf_i`, `eni_n_i`, `rfsel_i`, `enrf_n_i`, `enf_n_i`, `fsel_i`, `oef_n_i`, `oes_n_i`, `slave_n_i`, `f_ext_i`, `flags_ext_i`, `f_o`, `f_oe_o`, `flags_o`, `flags_oe_o`, `mserr_o`).
   - Implement all 8 input bus modes (`M16..M14`: Modes 1/2/5/6 falling-edge `RT_q`/`ST_q`; Modes 3/4/7/8 rising-edge `RT_q`/`ST_q`) + `Load Mode Register` (`I_q[4:0] == 5'b11111`) + `M17`/`M18` F/Status transparent feedthrough + `M20..M19` Flow-through, Single-Pipeline, and Double-Pipeline execution (`Figures 2–8`).
3. **Verification**:
   - External exact-rational Python oracle (`scripts/generate_oracle.py`) + `--check-table` self-checks across `Table 1/3/4/5/6`, `Appendices A/B/C`, and all 8 I/O Modes.
   - C++ ALU differential driver (`tb/tb_am29c327_alu.cpp`) testing >=100,000 random + boundary cases across IEEE/DEC/IBM/Integer, mixed precisions, all 6 rounding modes, and sign-change combinations against Python `Fraction` oracle.
   - Full pin-level Verilator cycle/half-cycle lockstep driver (`tb/tb_top.sv`, `tb/tb_am29c327_driver.cpp`) exercising all 8 I/O Modes, `M17`/`M18` FT, Flow-through + Single-Pipeline + Double-Pipeline MAC (`T` forwarding from next cycle), `RF0..RF7` mixed-precision storage, `FSEL`, `OEF`/`OES`/`SLAVE`/`MSERR`.
   - Formal (`formal/amd_am29c327.sby` + `formal/amd_am29c327_props.sv`) + Yosys synthesis (`scripts/run_synth.sh`).
