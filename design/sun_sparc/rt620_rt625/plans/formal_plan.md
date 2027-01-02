# Formal Verification Plan — Ross hyperSPARC (`sun_sparc/rt620_rt625`)

Four bounded formal harnesses executed via `sby` (if installed) or `yosys` (`prep -top <top>; flatten; async2sync; opt -fast; dffunmap; write_smt2 -wires`) + `yosys-smtbmc -s z3 --unroll`:

1. `rt620_rt625_formal_alu` (depth 2): ALU ops, tagged overflow, `MULSCC`, mul/div exclusion, `eval_icc` identities, plus covers.
2. `rt620_rt625_formal_srmmu_perm` (depth 2): exhaustive 64-entry Table H-6 permission check, plus covers.
3. `rt620_rt625_formal_regfile` (depth 5, `NWINDOWS = 8`): `%g0 == 0`, `o`↔`i` aliasing across all 8 windows incl. `7 ↔ 0` wrap, local isolation, plus cover.
4. `rt620_rt625_formal_muldiv` (depth 70): handshake latency, multiply edge cases, div-by-zero, V8 64÷32 saturation/clamping, plus covers.
