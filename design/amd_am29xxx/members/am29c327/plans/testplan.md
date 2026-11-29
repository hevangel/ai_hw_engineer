# Am29C327 testplan

1. **Transcription guard & oracle self-check (`python3 scripts/generate_oracle.py --check-table`)**:
   - Assert IEEE 754 (normal, denormal, +-0, +-Inf, QNaN/SNaN, Affine/Projective, TRP +-192/+-1536, SU, SAT), DEC F/D/G (reserved operand, flush underflow, unbiased DEC rounding), IBM S/370 SP/DP (`BS` significance mask, `BU` underflow mask, hex exponent shifts), constants (`0, 0.5/-1, 1, 2, 3, pi/-2^63`), Table 4/5 sign-change combos, Table 6 flags, and all 8 input bus modes against `Fraction` arithmetic.
2. **ALU differential (`tb/tb_am29c327_alu.cpp`, >=100,000 cases)**:
   - Compare combinational `amd_am29c327_alu` directly against the external `Fraction` oracle across all opcodes (`IF=0/1`, `MOVE P`), format pairs (`IEEE/DECD/DECG/IBM`), mixed precisions (`S/DP`, `S/DS`, `S/DF`), all 6 rounding modes (`RM0..2`), and randomized/boundary operands (`0 failures`).
3. **Full pin-level lockstep simulation (`scripts/run_sim.sh`)**:
   - Step half-cycles (`clk 0 -> 1 -> 0`) through `tb_top` exercising:
     - All 8 Input Bus Modes (`M16..M14 = 000..111`), single-precision & double-precision R/S loads, `ENR`/`ENS` hold.
     - `Load Mode Register` updates (`M0..M20`), `M17` (`F` FT) & `M18` (`Status` FT) transparent vs clocked paths, `ENF` & `ENI` & `ENRF` gating.
     - `RF0..RF7` mixed-precision writes & reads via `PSEL`/`QSEL`/`TSEL` + Newton-Raphson `RECIPROCAL SEED` iteration sequence + MAC sum-of-products.
     - Flow-through (`M20=0`), Single-Pipelined (`M20=1, M19=0`), and Double-Pipelined MAC (`M20=1, M19=1`, checking `T` injection from following cycle).
     - `FSEL` MSW/LSW output mux, `OEF`/`OES`/`SLAVE` tri-state control, and `MSERR` error injection on both Master and Slave.
4. **Lint, Formal, Synthesis**:
   - `verilator --lint-only -Wall --top-module amd_am29c327` (0 errors, 0 warnings).
   - SymbiYosys (`bmc` + `cover` on control/bus wrapper invariants: output mux, OE/SLAVE/MSERR, input router/enable contracts, `M17`/`M18` bypass, with wrapper-level blackbox or full ALU depending on solver runtime).
   - Yosys synthesis `synth -top amd_am29c327; check -assert` (testing reduced `AW=256` ALU + full top module).
