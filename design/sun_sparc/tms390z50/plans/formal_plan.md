# Formal Verification Plan — SuperSPARC (`sun_sparc/tms390z50`)

Four bounded formal harnesses executed via `sby` (if installed) or `yosys` (`prep -top <top>; flatten; async2sync; opt -fast; dffunmap; write_smt2 -wires`) + `yosys-smtbmc -s z3 --unroll` (both BMC and cover):

1. `tms390z50_formal_alu` (depth 2): proves `ADD`/`SUB`/`TADDcc`/`TSUBcc`/`TADDccTV`/`TSUBccTV`/`MULSCC` semantics, SPARC V8 mul/div exclusion from combinational ALU, and complementary `eval_icc` identities, plus cover checks.
2. `tms390z50_formal_srmmu_perm` (depth 2): exhaustively proves all 64 `(AT, ACC)` pairs of `srmmu_check_perm` against an independent boolean transcription of SPARC V8 Appendix H Table H-6, plus cover checks.
3. `tms390z50_formal_regfile` (depth 5, `NWINDOWS = 8`): proves `%g0 == 0` invariant, `o`↔`i` window aliasing across all **8** windows including `7 ↔ 0` wrap-around, and local register isolation (with cycles 2–3 writes constrained to idle or `%g0`), plus cover of `win_a == 7 && saved_o != 0`.
4. `tms390z50_formal_muldiv` (depth 70): proves handshake completion (`done` asserts at exact latency), multiply edge cases, div-by-zero, and exact SPARC V8 64÷32 division saturation/clamping rules via symbolic `case_sel`, plus cover checks.
