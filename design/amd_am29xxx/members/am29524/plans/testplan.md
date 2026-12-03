# Am29524 Verification Plan

1. **Transcription Guard (`generate_oracle.py --check-table`)**
   - Verify 14-deep cascade push (`A0..A6 -> B0..B6`, verifying full flush latency across 14 clocks).
   - Verify independent B-stack shift (`A` holds while `B` shifts 7 times) and A-stack shift (`B` holds while `A` shifts 7 times).
   - Verify Hold (`I1 I0 = 11`) leaves all 14 registers unchanged.
   - Verify all 16 MUX select slots (`A0..A6`, `Zero=0x00` at slot 7, `B0..B6`, and combinational `D` feedthrough at slot 15 tracking `d_i` without a clock edge) plus `OE#` gating.
2. **Lockstep Simulation (`run_sim.sh`)**
   - Directed fill/drain sequences for cascade 14-deep push, A-stack shift, B-stack shift, hold, Zero/D combinational sweep across all 16 MUX indices, and `OE#` toggling, followed by 4,000 pseudorandom clock-and-control vectors checked against an independent Python shadow model (`verify_random`).
3. **Formal Verification (`run_formal.sh`)**
   - Structural shadow (`sh_a0..sh_a6`, `sh_b0..sh_b6`) aligned at `initial` with `assume`, asserted equal continuously in `always @*` (`bmc` + 1-step `prove` k-induction).
   - Combinational MUX & OE# equivalence assertions across all 16 `S3..S0` codes.
   - Non-vacuous `cover` traces reaching all 4 instructions, non-zero A6->B0 cascade, Zero output, D feedthrough != B6, and active/tri-state `OE#`.
4. **Synthesis (`run_synth.sh`)**
   - Clean generic/standard synthesis in Yosys with `check -assert` (`112` FFs for Am29524).
