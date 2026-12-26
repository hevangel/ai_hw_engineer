# Formal Verification Plan — microSPARC (`sun_sparc/tms390s10`)

Four bounded/inductive formal harnesses executed via `sby` (if installed) or `yosys` + `yosys-smtbmc -s z3`:

1. `tms390s10_formal_alu`: proves `ADD`/`SUB`/`TADDcc`/`TSUBcc`/`TADDccTV`/`TSUBccTV`/`MULSCC` semantics and complementary `eval_icc` identities, plus cover checks.
2. `tms390s10_formal_regfile`: proves `%g0 == 0` invariant, `o`↔`i` window aliasing across all 7 windows including `6 ↔ 0` wrap-around, and local register isolation, plus cover checks.
3. `tms390s10_formal_srmmu_perm`: exhaustively proves all 64 `(AT, ACC)` pairs of `srmmu_check_perm` against an independent boolean transcription of SPARC V8 Appendix H Table H-6, plus cover of OK/protection/privilege outcomes.
4. `tms390s10_formal_muldiv`: proves handshake completion (`done` asserts cleanly), exact multiply edge cases (`0`, `1`, `-1`, `INT32_MIN`), and exact division saturation/clamping (`INT64_MIN / -1`, `INT64_MIN / 1`, `UINT64_MAX / 1`, `INT32_MIN / 1`).
