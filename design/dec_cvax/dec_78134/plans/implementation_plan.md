# CFPA 78134 Implementation Plan
1. `src/dec_78134_pkg.sv`: VAX F/D/G pack/unpack & enums (no `return` statements).
2. `src/dec_78134_addsub.sv`: combinational F/D/G add/sub/normalize/pack.
3. `src/dec_78134_muldiv.sv`: 4-cycle radix-16 (64×16) multiply & 32-cycle radix-4 (128÷64) divide with formal cycle bounds.
4. `src/dec_78134_cvt.sv`: integer/float conversions & `EMOD*` normalization.
5. `src/dec_78134.sv`: coprocessor wrapper (`EMODG` `op_c[15:5]`, `EDIV` overflow, `FOVF`/`FUVF`).
6. Formal (`formal/dec_78134.sby`), SIMH oracle (`tb/simh_cfpa_oracle.py`), scripts, synthesis, report.
