# Test Plan — microSPARC (`sun_sparc/tms390s10`)

- **Lint**: `verilator --lint-only -Wall -Isrc` on all RTL files (0 errors, 0 warnings).
- **Differential scenarios (`tb/run_diff.py` vs. `tb/sparc_v8_oracle.py`)**:
  - `psr_id_and_v8_alu`, `v8_umul_smul`, `v8_udiv_sdiv`, `v8_div_by_zero`, `v8_stbar_flush_rdy`, `mulscc_compat`
  - `windows_7_spill_fill` (real recursive spill/fill across 7 windows)
  - `branches_delay_annul`, `ldst_asi_atomic` (incl. `ASI 0x20`, `0x36`, `0x37`)
  - `srmmu_translate_4kb` (3-level walk, `R`/`M` writeback, `ASI 0x03` probe)
  - `srmmu_large_pages` (L1 16 MB + L2 256 KB)
  - `srmmu_fault_prot_priv` (`FT=1/2/3`, `SFSR`/`SFAR`, `OW`, clear-on-read)
  - `srmmu_nofault_mode` (`MCR.NF=1`)
  - `irq_external_pil` (PIL masking + external IRQ + `RETT`)
  - Traps: `traps_ticc`, `trap_unimp`, `trap_fp_disabled`, `trap_cp_disabled`, `trap_align_ld`, `trap_odd_ldd`, `trap_bad_wrpsr`, `trap_priv_user`, `trap_rett_roundtrip`, `error_mode_et0`
- **Real compiled SPARC V8 C workload (`tb/sw/`)**: recursive `fib(12)`, `smul`/`umul`/`sdiv`/`udiv` checksum, CRC-32, and sorting verified in lockstep on RTL and oracle (and cross-checked against host C / `qemu-sparc -cpu TI-MicroSparc-I` when toolchain is available).
- **Synthesis**: Yosys 0.33 `proc; opt; fsm; opt; memory; opt; check -assert; stat`.
