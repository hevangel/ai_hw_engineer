# Verification Report — AMD Am29050

## Reproduction Command

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh design/amd_am29xxx/members/am29050/scripts/run_all.sh
```

## Observed Gate Results

| Gate | Result | Evidence |
|---|---|---|
| Verilator lint (`-Wall`) | PASS | 0 warnings / 0 errors on `amd_am29050` + `amd_am29050_fpu` + `amd_am29050_btc` + shared ALU/MMU |
| Independent IEEE-754 FPU Oracle (`generate_fpu_oracle.py`) | PASS | `FPU_UNIT: total=957 failures=0` across SP/DP `FADD/DADD/FSUB/DSUB/FMUL/DMUL/FDIV/DDIV/FDMUL/FEQ/DEQ/FGT/DGT/FGE/DGE/SQRT/CONVERT` |
| CPU Oracle self-check (`--check-table`) | PASS | `CHECK_TABLE PASSED` |
| Simulation Stage 1 (Oracle lockstep) | PASS | 3 seeds × 257 steps across simple, pipelined+burst, and waitstate modes (`0` mismatches) |
| Simulation Stage 2 (Bus protocols & 1 KB BTC) | PASS | Reset/CNTL/LoadTest/MSERR/TEST/Burst1KB/LOADM-wrap/STOREM-wrap/Coproc-CDA/LOADSET-LOCK/BREQ-BGRT/BTC/DERR |
| Simulation Stage 3 (MMU/RMU/FPU/IBP/Monitor/CC/Async) | PASS | 4 KB TLB + RMU0 translation + hardware `FADD`/`FMUL`/`FDIV`/`SQRT`/`MTACC`/`FMAC`/`MFACC`/`DADD`/`FGT`/`FEQ` + CC Accumulator `gr2`/`gr3` + `CFG.PRL == 0x20` + Hardware Breakpoint `IBA0`/`IBC0` + Monitor Mode (`RSN == 15`, ROM `0x10`) + Timer/WAIT/INTR0/`WARN_n` |
| Simulation Stage 4 (Real 29K software) | PASS | Native FPU loop (`CONVERT`+`FMAC`+`FADD`+`SQRT` = `22.5f -> 5.0f`) + authentic 1997 G11 boot ROM (`453` steps matched in `4,591` cycles against `nanochess/Am29000`) |
| Formal Prove (`smtbmc yices`, depth 2) | PASS | `DONE (PASS, rc=0)` |
| Formal BMC (`smtbmc yices`, depth 8) | PASS | `DONE (PASS, rc=0)` |
| Formal Cover (`smtbmc yices`, depth 13) | PASS | `DONE (PASS, rc=0)` — all 7 liveness covers reached |
| Synthesis (`yosys synth -top amd_am29050 -noabc`) | PASS | `825944` top-level cells + 4 submodules (`amd_am29000_alu`, `amd_am29000_mmu`, `amd_am29050_btc`, `amd_am29050_fpu`), `0` check problems |

## Known Limitations

- Single synchronous clock domain (`clk`); `INCLK`/`SYSCLK`/`PWRCLK` clock-divider pads are outside digital RTL scope.
- `ASSUMPTION-050-FPU-01`: Subnormal FP inputs/outputs flush to signed zero.
- `ASSUMPTION-050-FPU-02`: `FDIV`/`DDIV`/`SQRT` execute iteratively (1 bit/cycle) while asserting `busy_o`.
- `ASSUMPTION-050-EAG-PAC`: Microarchitectural PAC and EAG are non-programmer-visible and not modeled separately.
