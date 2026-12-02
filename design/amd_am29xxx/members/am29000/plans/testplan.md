# Test Plan: am29000

## Overview

Verification strategy for `amd_am29000` combining an external specification-derived
Python oracle (`scripts/generate_oracle.py`), independent third-party cross-checking
(`nanochess/Am29000`), and a 4-stage Verilator C++ bus-protocol/differential harness
(`tb/tb_top.sv` + `tb/tb_am29000_driver.cpp`).

## Testbench Architecture

```
scripts/run_sim.sh
├── scripts/generate_oracle.py (--check-table + vector generation)
│   ├── vectors_29000/29001/29002.txt (257 seeded steps each)
│   ├── sw_vectors.txt (216 real 29K benchmark steps)
│   └── g11_vectors.txt (453 1997 G11 boot ROM steps, 449 nanochess-checked)
└── Verilator tb_top + tb_am29000_driver.cpp (cycle-accurate 3-bus responder)
    ├── Stage 1: Multi-seed & multi-timing lockstep (simple, pipe+burst, waitstates)
    ├── Stage 2: Hardware bus channel, arbitration, TEST_n/MSERR_n & BTC suite
    ├── Stage 3: MMU/TLB, protection, VF=1 vector fetch, timer, WAIT, INTR & WARN_n
    └── Stage 4: SW benchmark & authentic 1997 G11 boot ROM regression
```

## Test Stages

- **Stage 1 — Oracle Lockstep**: Replays `vectors_29000`, `vectors_29001`, and `vectors_29002` (257 steps each), verifying exact post-instruction `pc1`, `next_pc1`, `cps`, `cfg`, `sr`, `q`, `sp`, `halted`, and inspected GPRs (including deferred load writebacks) under `simple` (`PEN_n=1`), `pipe_burst` (`PEN_n=0, IBACK_n/DBACK_n=0`), and `waitstate` (`i_wait=2, d_wait=1`) bus profiles.
- **Stage 2 — Hardware Bus & Control Suite**: Covers `CNTL[1:0]` reset-halt (`10`) / Load-Test (`00`) / Normal (`11`), `STAT[2:0]`, `TEST_n=0` output tri-state with active `MSERR_n` compare, 1 KB burst preemption and IPB suspension/reactivation, `LOADM`/`STOREM` crossing 1 KB boundaries and register wrap (`127->128`, `255->128`), coprocessor `CDA_n` + `CPS.CA`, `LOADSET` + `LOCK_n`, `BREQ_n`/`BGRT_n`/`BINV_n`, BTC allocation/hit/`INV`, and `DERR_n` bus fault + `CHC.TF`.
- **Stage 3 — MMU, Protection & Async Suite**: Covers `MTTLB`/`MFTLB` 4 KB pages, Supervisor (`TID=0`) vs. User (`TID=PID`) lookups, `IO=1` routing, `LOADSET` RW protection fault with `CFG.VF=1`, programmable timer (`TMC`/`TMR`), `WAIT` mode (`CPS.WM=1`), masked `INTR_n[0] > INTR_n[3]` preemption, and falling-edge `WARN_n` jump to `0x0000_0010`.
- **Stage 4 — Software & G11 Boot ROM**: Executes compiled Am29000 multiply (`83810205`) / Fibonacci (`77`) code and 453 instructions of authentic 1997 G11 boot ROM in pipelined+burst mode.

## Pass/Fail Criteria

- `generate_oracle.py --check-table` passes before vector replay.
- Zero architectural mismatches across Stages 1 and 4 and all Stage 2/3 assertions pass (`TEST PASSED`).
