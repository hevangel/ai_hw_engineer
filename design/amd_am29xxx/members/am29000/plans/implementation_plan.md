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
amd_am29000 (top)
├── fetch        — Branch Target Cache, instruction channel sequencer
├── decode       — instruction decode, pipeline control
├── execute      — integer ALU, shifter, multipliers (ASMUL/SMULU),
│                  load/store data alignment
├── regfile      — 192 x 32-bit file, procedure-window (FP/SP) banking
├── mmu          — 64-entry TLB, address translation, protection, reload
├── channel      — address/data/instruction bus protocols: simple,
│                  pipelined, burst; arbitration, BINV cancel, LOCK
├── exceptions   — interrupt/trap vectoring, WARN, sequencing
├── sysctl       — clock/domain control, master/slave, reset
└── coproc_if    — Am29027 transaction interface (instruction/data tie-in)
```

## Implementation Phases

### Phase 0: Contract derivation (current)
- [x] Bind sources (datasheet chapter + 1987 User's Manual + nanochess
      emulator cross-reference), render/extract text
- [x] Seed `spec/spec.md` with the sourced device contract
- [ ] Derive each `[derive]` section: pins, channel protocols, pipeline
      stage behavior, register model, TLB walk/reload, exceptions,
      reset, timing tables
- [ ] Table-transcription self-check in the oracle

### Phase 1: Oracle
- [ ] Exact-rational instruction-level oracle (Python) over the
      architectured state (GPRs, MMU, PC, channels)
- [ ] Bus-protocol cycle model for simple/pipelined/burst accesses
- [ ] Cross-check instruction semantics against the nanochess emulator
      (independent-oracle requirement for CPU-class members)

### Phase 2: RTL
- [ ] Module skeleton + port list from the pin description
- [ ] Pipeline + regfile + ALU/shift/load-store
- [ ] MMU/TLB, channel protocols, exceptions, coprocessor interface
- [ ] Lint clean under `verilator --lint-only -Wall`

### Phase 3: Verification
- [ ] Instruction differential vs the oracle (seeded, boundary-biased)
- [ ] Bus lockstep (protocol-aware transaction streams)
- [ ] Real-software regression (authentic 29K code; the 29027 member's
      harness pattern) per the escaped-defect rules
- [ ] Formal properties on pipeline control; synthesis gate

## Design Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Verification core | External exact oracle + emulator cross-check | AGENTS.md escaped-defect rules for CPU-class designs |
| Bus model | Cycle-accurate transaction streams in lockstep | Matches the family's am29027 protocol gate |
| Reset | Asynchronous SYSCTL reset per datasheet | Contract fidelity |

## Dependencies

- am29027 member (coprocessor companion) — implemented; its harness
  patterns are reused.

## Schedule

| Milestone | Status |
|-----------|--------|
| Sources bound, spec seeded | 2026-11-28 |
| Contract derivation complete | pending |
| Oracle + self-check green | pending |
| RTL complete, lint clean | pending |
| Differential + lockstep green | pending |
| Formal/synthesis gates | pending |
