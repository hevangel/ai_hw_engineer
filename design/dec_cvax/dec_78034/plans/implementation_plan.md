# CVAX 78034 Implementation Plan
1. `src/dec_cvax_pkg.sv`: PSL, IPRs (`CADR=37`, `MSER=39`, `SID=0x0A00_0006`), SCB vectors.
2. `src/dec_78034_decode.sv`: 187-op CVAX decoder promoting `CMPC3`/`CMPC5`/`LOCC`/`SKPC`/`SCANC`/`SPANC` to native `CLS_STR`.
3. `src/dec_78034_ifetch.sv`: 12-byte prefetch buffer with deferred speculative fault delivery.
4. `src/dec_78034_alu.sv`: VAX integer/logical/shift/bitfield ALU with exact signed-compare `ALU_CMP`.
5. `src/dec_78034_mmu.sv`: 28-entry TB, 2-level `P0`/`P1`/`S0` MMU, 16-entry protection table, `PROBER`/`W`.
6. `src/dec_78034_cache.sv`: 1 KB 2-way set-associative physical write-through I/D cache (`CADR`-controlled).
7. `src/dec_78034.sv`: top-level CPU integrating all submodules + `dec_78134` CFPA.
