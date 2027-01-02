# CFPA 78134 Formal Verification Plan
- `prove_cvt` (`bmc` depth 1, `yices`): `-DFORMAL_CVT` conversion invariants.
- `prove_addsub` (`bmc` depth 1, `yices`): `-DFORMAL_ADDSUB` F-float commutativity.
- `bmc_top` (`bmc` depth 6, `z3`): handshake invariants + full 4-cycle radix-16 multiply completion proof.
- `cover_top` (`cover` depth 8, `z3`): non-vacuity covers for 4-cycle mul completion, `ADD`, `SUB`, `CVT`, `RESOP`, `FOVF`, `FDIVZ`, `!cmd_ready`.
