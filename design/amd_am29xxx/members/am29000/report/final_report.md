# Final Design Report: am29000

## 1. Executive Summary

The AMD Am29000 32-bit three-bus RISC processor core (`amd_am29000`) is
implemented, lint-clean, functionally verified across four simulation stages
(including authentic 1997 G11 boot ROM code cross-checked against the
independent `nanochess/Am29000` reference model), formally proved by
k-induction/BMC/cover, and synthesized cleanly in Yosys 0.71.

## 2. Design Overview

- Module: `amd_am29000` (with `amd_am29000_pkg`, `amd_am29000_alu`, `amd_am29000_mmu`, `amd_am29000_btc`)
- Issue: [#158](https://github.com/hevangel/ai_hw_engineer/issues/158) (Am29xxx series [#126](https://github.com/hevangel/ai_hw_engineer/issues/126))
- Contract: Publication # 09075 Rev. C Amendment 0 (Nov 1989, *1990 29K Family Data Book* pp. 1-3..1-111) + *1987 Am29000 User's Manual*
- Designer: AI Hardware Engineer
- Date: 2026-11-29

## 3. Verification Status

### 3.1 Simulation Results (`scripts/run_sim.sh`)

Oracle self-check (`python3 scripts/generate_oracle.py --check-table`):
`CHECK_TABLE PASSED: all Am29000 opcode, arithmetic, alignment, TLB, trap, and reset checks verified.`

| Stage / Case | Scope & Config | Result |
|---|---|---|
| Stage 1 (`seed_29000_simple`) | 257 steps, simple non-pipelined bus (573 total cycles) | PASS (0 mismatches) |
| Stage 1 (`seed_29000_pipe_burst`) | 257 steps, `PEN_n=0` + IF/data burst (to cycle 907) | PASS (0 mismatches) |
| Stage 1 (`seed_29000_waitstate`) | 257 steps, waitstates `i_wait=2, d_wait=1` (to cycle 1997) | PASS (0 mismatches) |
| Stage 1 (`seed_29001_simple`) | 257 steps, independent seed 29001 (to cycle 2570) | PASS (0 mismatches) |
| Stage 1 (`seed_29002_simple`) | 257 steps, independent seed 29002 (to cycle 3143) | PASS (0 mismatches) |
| Stage 2 (`Stage2_BusProtocols`) | Reset/CNTL/Load-Test/`TEST_n`/`MSERR_n`/Burst-1KB/`LOADM`-wrap/`STOREM`-wrap/`CDA_n`/`LOADSET`-`LOCK_n`/`BREQ_n`-`BGRT_n`/`BTC`/`DERR_n` | PASS |
| Stage 3 (`Stage3_MMU_Traps_Async`) | 4KB TLB/`MFTLB`/`MTTLB`/IO space/`LOADSET` RW prot + `CFG.VF=1`/Timer/`WAIT`/`INTR_n` priority/`WARN_n` | PASS |
| Stage 4 (`sw_benchmark_pipe_burst`) | 216 steps real 29K multiply (`83810205`) & Fibonacci (`77`) kernel | PASS (0 mismatches) |
| Stage 4 (`g11_1997_boot_rom_pipe_burst`) | 453 steps authentic 1997 G11 boot ROM (`449` `nanochess/Am29000` cross-checked) | PASS (0 mismatches) |

Code line/toggle/FSM coverage (`scripts/run_coverage.sh`) was not separately gated in `run_all.sh`; verification relies on multi-stage lockstep, directed protocol/MMU suites, real-software/G11 replay, and formal reachability.

### 3.2 Formal Verification Results (`scripts/run_formal.sh`, SBY + Yices)

| Task | Engine | Scope / Depth | Result |
|---|---|---|---|
| `bmc` | `smtbmc yices` | Bounded safety assertions, depth 10 | PASS |
| `prove` | `smtbmc yices` | Basecase + k-induction (`depth 2`) on combinational & 1-step sequential invariants (`rst_n`, `TEST_n`/`MSERR_n`, `BGRT_n` mutex, shared `A[31:0]` mutex, `ipb_cnt_q <= 4`, `LOCK_n` blocking `BGRT_n`, `WARN_n` vector entry) | PASS |
| `cover` | `smtbmc yices` | Depth 13; all 7 targets (`!bgrt_n_o`, `!dreq_n_o`, `STAT_TRAP`, `!ireq_n_o`, `!ibreq_n_o` at step 6; `STAT_EXEC` at step 8; `ipb_cnt_q == 3'd4` at step 10) | PASS |

### 3.3 Lint and Synthesis (`run_all.sh`, `scripts/run_synth.sh generic`)

| Check | Tool | Result |
|---|---|---|
| Lint | `verilator --lint-only -Wall --top-module amd_am29000` | PASS (0 warnings, 0 errors) |
| Synthesis | Yosys 0.71 (`synth -top amd_am29000 -noabc; check -assert; stat`) | PASS (`0 problems`, `510,978` hierarchical cells, `16,340` FFs) |

## 4. Known Issues, Scope & Assumptions

- **Documented assumptions**: `ASSUMPTION-01..08` in [spec/spec.md](../spec/spec.md) (deterministic reset of unreset arrays for formal/sim, synchronous single-clock `clk` modeling of `INCLK`/`SYSCLK`/`PWRCLK`, split 3-state/bidir pad enables `bus_oe_o`/`d_oe_o`/`stat_oe_o`, `CFG.PRL=8'h00`, synchronous sampling, `MSERR_n` comparator enablement, Rev. C vs 1987 UM opcode table selection, and documented `nanochess/Am29000` divergences).
- **Floating-point & multi-cycle math traps**: `0xDE..0xE6` and `0xEA..0xF9` architecturally trap to their specified vectors (`VEC 24..63`, saving `IPC/IPA/IPB` and `EXOP`) per 1990 Data Book Figure 54; floating-point execution is external via coprocessor (`Am29027`) or OS trap handlers, matching silicon Am29000 behavior.
- **Synthesis script flag**: `scripts/run_synth.sh` passes `-noabc` during Yosys `synth` for bounded runtime on the 192×32 register file + 64-entry TLB + 512B BTC.

## 5. Sign-off

| Criterion | Status |
|---|---|
| RTL frozen | Verified |
| Formal clean (`bmc` / `prove` / `cover`) | PASS |
| Simulation Stages 1–4 (Oracle + `nanochess` + G11 boot ROM) | PASS |
| Verilator `--lint-only -Wall` clean | PASS |
| Yosys synthesis & `check -assert` clean | PASS |

## 6. Appendix

### Resource Utilization (Yosys 0.71 `-noabc`, Hierarchical)

```
=== amd_am29000 ===
   510978 amd_am29000 (total incl. submodules; 469497 local)
     4890 amd_am29000_alu
    17162 amd_am29000_btc
    19429 amd_am29000_mmu

    76385 wires (515942 bits)
      107 ports (845 bits)
   510978 cells
    47025   $_AND_
        1   $_DFFE_PN0N_
    16107   $_DFFE_PN0P_
       17   $_DFFE_PN1P_
      200   $_DFF_PN0_
       15   $_DFF_PN1_
   402179   $_MUX_
     1869   $_NOT_
    42673   $_OR_
      892   $_XOR_
```

