# AM29527 Verification Plan

- Run `generate_oracle.py --lsb --check-table` to verify Q15 landmarks and
  half-wave symmetry.
- Lint `amd_am29527` wrapping `amd_am29526 #(.IS_COS(1'b0), .IS_LSB(1'b1))`.
- Run SymbiYosys `bmc`, `prove`, `cover` (`smtbmc z3`) against active variant invariants.
- Exhaustively simulate all `2,048 x 8 = 16,384` input/enable combinations.
- Synthesize cleanly in Yosys (`check -assert`, `0` FFs).
