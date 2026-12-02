# Verification Plan — AMD Am29005

- **Lint**: `verilator --lint-only -Wall` on `amd_am29005` + shared Am29000 sources.
- **Formal (SBY `bmc`/`prove`/`cover`)**: Inherits Am29000 core properties plus Am29005 invariants (`mpgm_o == 2'b00`, no BTC hit, no TLB translation requests).
- **Simulation**:
  - Stage 1: Multi-seed, multi-timing (simple, pipelined+burst, waitstate) lockstep against independent Python oracle (`generate_oracle.py`).
  - Stage 2: Hardware protocols (Reset, `CNTL`, `TEST_n`/`MSERR_n`, 1 KB burst split, `LOADM`/`STOREM` wrap, `CDA_n`, `LOADSET`/`LOCK_n`, `BREQ_n`/`BGRT_n`, `DERR_n`) plus assertion that taken-branch loop produces `btc_hits == 0`.
  - Stage 3: Am29005 no-MMU physical pass-through with `CPS.PD=0`/`CPS.PI=0`, `MTTLB`/`MFTLB` returning 0, `MPGM == 2'b00` on every cycle, plus Timer, `WAIT`, `INTR_n` priority, `WARN_n`.
  - Stage 4: Compiled Am29000 arithmetic/Fibonacci kernels and 453-step authentic 1997 G11 boot ROM excerpt cross-checked against `nanochess/Am29000`.
- **Synthesis**: Yosys `synth -top amd_am29005 -noabc`, `check -assert`, `stat`.
