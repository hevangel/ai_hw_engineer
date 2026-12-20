# Implementation Plan: AMD Am29000

## Overview

Reconstruction of the Am29000 Streamlined Instruction Processor
(Publication # 09075 Rev. C Amendment 0, November 1989): a 32-bit
three-bus RISC core with a four-stage pipeline, 192-register file, a
64-entry TLB, a 512-byte Branch Target Cache, burst-mode channel
protocols and a coprocessor port to the Am29027.

The contract lives in `spec/spec.md` (datasheet section references) and
the 1987 *Am29000 User's Manual* for instruction semantics. This member
follows the am29027 flow: external exact-oracle first, RTL against it,
then lint/formal/synthesis gates.

## Architecture

```
src/
├── amd_am29000_pkg.sv — SPR indices, CPS/CFG/STAT constants, trap vector numbers
├── amd_am29000_alu.sv — 32-bit integer/funnel/mul-div-step/compare/assert datapath
├── amd_am29000_mmu.sv — 64-entry 2-way set-associative TLB (1/2/4/8 KB, LRU, R/W/X + LOADSET RW)
├── amd_am29000_btc.sv — 512-byte (32 × 4-word, 2-way) Branch Target Cache
└── amd_am29000.sv     — Top-level 141-pin core: 4-entry IPB, 192×32 GPR file, 3-bus channels, traps/IRQs/WARN/timer, BREQ/BGRT/BINV/LOCK, CNTL, MSERR
```

## Implementation Phases

### Phase 0: Contract derivation (complete)
- [x] Bind sources (datasheet chapter + 1987 User's Manual + `nanochess/Am29000` emulator cross-reference), render/extract text
- [x] Complete `spec/spec.md` across pins, channel protocols, pipeline stages, register model, TLB reload, exceptions, reset, and assumption ledger (`ASSUMPTION-01..08`)
- [x] Table-transcription self-check (`generate_oracle.py --check-table`)

### Phase 1: Oracle & Cross-Reference (complete)
- [x] Instruction-level architectural Python oracle (`scripts/generate_oracle.py`)
- [x] Seeded instruction streams (`29000`, `29001`, `29002`), SW benchmarks, and 1997 G11 boot ROM trace cross-checked against `nanochess/Am29000` (`449` checked steps)

### Phase 2: RTL (complete)
- [x] Modular SystemVerilog RTL (`src/amd_am29000_*.sv`, `src/amd_am29000.sv`) exposing all 141 signal-pin functions
- [x] Lint clean under `verilator --lint-only -Wall`

### Phase 3: Verification & Synthesis (complete)
- [x] Stages 1–4 C++/Verilator simulation (`tb/tb_top.sv`, `tb/tb_am29000_driver.cpp`)
- [x] Formal `bmc`/`prove`/`cover` (`formal/amd_am29000.sby`, `formal/amd_am29000_props.sv`)
- [x] Yosys generic synthesis (`scripts/run_synth.sh generic`)

## Design Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Verification core | External exact Python oracle + `nanochess/Am29000` cross-check | `AGENTS.md` CPU-class escaped-defect rules |
| Package constants | Constants-only `amd_am29000_pkg.sv`, local helper functions in RTL modules | Compatible with both Verilator 5.054 and Yosys 0.71 SV frontend |
| Bus & pin modeling | Cycle-accurate 3-bus responder + split `bus_oe_o`/`d_oe_o`/`stat_oe_o` | Verilator/Yosys cleanliness without internal tri-state drivers |

## Schedule

| Milestone | Status |
|-----------|--------|
| Sources bound, spec complete | Complete |
| Oracle + `--check-table` green | Complete |
| RTL complete, Verilator lint clean | Complete |
| Stages 1–4 differential, hardware bus/MMU & G11 ROM green | Complete |
| Formal (`bmc`/`prove`/`cover`) & Yosys synthesis green | Complete |
