# Formal Verification Plan: am29000

## Overview

This document defines the formal verification strategy for am29000.

## Formal Verification Scope

### In Scope (Formal)
- Interface protocol compliance
- Control logic properties
- FSM reachability and deadlock freedom
- Data integrity (FIFO, memory)
- Arbitration fairness

### Out of Scope (Simulation Only)
- Performance
- Full system integration
- Analog behaviors

## Property Categories

### Safety Properties (assert)

Properties that must always hold:

| ID | Property | Module | Priority |
|----|----------|--------|----------|
| S1 | Reset pin defaults (`CPS`, `CFG`, `CHC.CV`, bus/arb outputs inactive) | `amd_am29000` | P1 |
| S2 | Shared `A[31:0]` & channel mutex (`!((dreq\|pda) && (ireq\|pia))`, `dreq\|pda`, `ireq\|pia` mutex) | `amd_am29000` | P1 |
| S3 | `TEST_n=0` forces `bus_oe_o`/`d_oe_o`/`stat_oe_o=0` while `MSERR_n` compare remains active | `amd_am29000` | P1 |
| S4 | `ipb_cnt_q <= 3'd4` FIFO capacity bound | `amd_am29000` | P1 |
| S5 | `BGRT_n=0` enforces inactive request/OE pins; `LOCK_n=0` blocks `0->1` `bgrt_q` transition | `amd_am29000` | P1 |
| S6 | `WARN_n` latched falling edge transitions deterministically to `0x0000_0010` (`STAT_TRAP`, `CPS=0x0173`) | `amd_am29000` | P1 |

### Liveness Properties (cover)

Properties verified reachable from reset:

| ID | Property | Module | Priority |
|----|----------|--------|----------|
| L1 | `stat_q == STAT_EXEC` & `stat_q == STAT_TRAP` reachable | `amd_am29000` | P1 |
| L2 | Instruction (`!ireq_n_o`, `!ibreq_n_o`), data (`!dreq_n_o`), and bus grant (`!bgrt_n_o`) reachable | `amd_am29000` | P1 |
| L3 | Full 4-entry IPB (`ipb_cnt_q == 3'd4`) reachable | `amd_am29000` | P2 |

### Assumptions (assume)

Constraints on the environment:

| ID | Assumption | Rationale |
|----|------------|-----------|
| A1 | Reset asserted on initial cycle (`!formal_past_valid -> !rst_n`) | Standard synchronous reset assumption |

## Proof Strategy

| Task | Engine | Mode | Depth |
|------|--------|------|-------|
| `bmc` | `smtbmc yices` | `bmc` | `10` |
| `prove` | `smtbmc yices` | `prove` (k-induction) | `2` |
| `cover` | `smtbmc yices` | `cover` | `13` |

## File Organization

```
formal/
├── amd_am29000_props.sv  — Included in amd_am29000.sv under `ifdef FORMAL
└── amd_am29000.sby       — Multi-task SBY config (bmc, prove, cover)
```

## .sby Configuration

```ini
[tasks]
bmc
prove
cover

[options]
bmc: mode bmc
prove: mode prove
cover: mode cover
bmc: depth 10
prove: depth 2
cover: depth 13

[engines]
bmc: smtbmc yices
prove: smtbmc yices
cover: smtbmc yices
```

## Success Criteria

- All BMC proofs pass to specified depth (`10`)
- All unbounded k-induction proofs pass (`depth 2`)
- All 7 cover points reachable (`depth 13`)
- No vacuous proofs (`cover` confirms reachability)
- Clean with no timeout or unknown results

## Review Checklist

- [x] All specified properties captured
- [x] Assumptions are justified and minimal
- [x] No over-constraining (`cover` mode passes all 7 targets)
- [x] Proofs are non-vacuous
- [x] Results documented in `report/final_report.md`
