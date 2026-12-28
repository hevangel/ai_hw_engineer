# CVAX 78034 Formal Verification Plan
8 SymbiYosys (`read_slang`) tasks in `formal/dec_78034.sby`:
- `mmu_bmc` (depth 6, `yices`) & `mmu_cover` (depth 8, `z3`) on 28-entry TB MMU
- `alu_prove` (depth 1, `yices`) & `alu_cover` (depth 1, `yices`) incl. `ALU_CMP` signed-overflow cover
- `ifetch_prove` (`prove` depth 4, `yices`) & `ifetch_cover` (depth 8, `z3`) on 12-byte prefetch queue
- `cache_bmc` (depth 6, `yices`) & `cache_cover` (depth 8, `z3`) on 1 KB 2-way write-through I/D cache
