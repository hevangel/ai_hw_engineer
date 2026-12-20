# Verification Report — AMD Am29005

## Reproduction Command

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh design/amd_am29xxx/members/am29005/scripts/run_all.sh
```

## Observed Gate Results

| Gate | Result | Evidence |
|---|---|---|
| Verilator lint (`-Wall`) | PASS | 0 warnings / 0 errors on `amd_am29005` + shared Am29000 RTL |
| Oracle self-check (`--check-table`) | PASS | `CHECK_TABLE PASSED` |
| Formal BMC (`smtbmc yices`, depth 10) | PASS | `DONE (PASS, rc=0)` — proves `mpgm_o == 2'b00`, `if_need_itlb == 0`, `exec_need_dtlb == 0`, `branch_btc_hit == 0`, plus all Am29000 bus/control invariants |
| Formal Prove (k-induction depth 2) | PASS | `DONE (PASS, rc=0)` |
| Formal Cover (depth 13) | PASS | `DONE (PASS, rc=0)` — all 7 liveness covers reached |
| Simulation Stage 1 (Oracle lockstep) | PASS | 3 seeds × 257 steps across simple, pipelined+burst, and waitstate modes (`0` mismatches) |
| Simulation Stage 2 (Bus protocols & no-BTC) | PASS | Reset/CNTL/LoadTest/MSERR/TEST/Burst1KB/LOADM-wrap/STOREM-wrap/Coproc-CDA/LOADSET-LOCK/BREQ-BGRT/DERR + `btc_hits == 0` |
| Simulation Stage 3 (No-MMU & Async) | PASS | Physical pass-through with `CPS.PD=0`/`CPS.PI=0`, `MFTLB` returns `0`, `MPGM == 2'b00` every cycle, Timer/WAIT/INTR0-prio/`WARN_n` |
| Simulation Stage 4 (Real 29K software) | PASS | Compiled kernels (`216` steps) + authentic 1997 G11 boot ROM (`453` steps matched in `4,714` cycles against `nanochess/Am29000`) |
| Synthesis (`yosys synth -top amd_am29005 -noabc`) | PASS | `457220` cells, `7,401` flip-flops (`1 $_DFFE_PN0N_`, `7,384 $_DFFE_PN0P_`, `16 $_DFFE_PN1P_`), `0` check problems |

## Known Limitations

- Single synchronous clock domain (`clk`); `INCLK`/`SYSCLK`/`PWRCLK` clock-divider pads and analog electrical characteristics are outside digital RTL scope.
- `ASSUMPTION-07`: Supervisor `MTTLB` is a no-op and Supervisor `MFTLB` returns `32'd0` (User mode traps Vector 9).
