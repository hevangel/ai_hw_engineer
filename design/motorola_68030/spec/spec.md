# Specification: Motorola MC68030

## 1. Overview

The **Motorola MC68030** (announced **1987**) integrates an enhanced
MC68020 32-bit core with an on-chip **Paged Memory Management Unit
(PMMU)** (a subset of the MC68851), separate 256-byte instruction and
data caches (controlled via `CACR`), and synchronous burst-mode bus
support.

This design extends the repo's MC68020 core
(`design/motorola_68020/src/motorola_68020.sv`, PR #734, built on the
MC68010 core, PR #732, and the verified MC68000 core, PR #727, passing
1,000,058 / 1,000,060 SingleStepTests 680x0 vectors).

## 2. MC68030 Additions over MC68020

- **On-chip PMMU registers**:
  - `TC` (32-bit, reset `0`): Translation Control register (`TC[31]` enable `E`).
  - `SRP` (64-bit, reset `0`): Supervisor Root Pointer.
  - `CRP` (64-bit, reset `0`): CPU Root Pointer.
  - `TT0` (32-bit, reset `0`): Transparent Translation register 0.
  - `TT1` (32-bit, reset `0`): Transparent Translation register 1.
  - `MMUSR` (16-bit, reset `0`): MMU Status Register.
- **`PMOVE` instruction** (`1111_000_000_eeeeee` + ext word, privileged):
  - `ext[15:13] == 3'b010` (`TC`/`SRP`/`CRP`):
    - `ext[12:10] == 3'b000` → `TC` (32-bit)
    - `ext[12:10] == 3'b010` → `SRP` (64-bit, big-endian high/low)
    - `ext[12:10] == 3'b011` → `CRP` (64-bit, big-endian high/low)
  - `ext[15:13] == 3'b000` (`TT0`/`TT1`):
    - `ext[12:10] == 3'b010` → `TT0` (32-bit)
    - `ext[12:10] == 3'b011` → `TT1` (32-bit)
  - `ext[15:13] == 3'b011` (`MMUSR`): 16-bit
  - Direction `ext[9]`: `0` = memory → PMMU reg, `1` = PMMU reg → memory.
  - Traps to vector 8 (Privilege Violation) when `SR.S == 0`.
- **`PFLUSHA` instruction** (`1111_000_000_000000` + ext `0010_0100_0000_0000`, privileged):
  - Pulses `atc_flushed` (clears internal ATC flush latch / counter).
  - Traps to vector 8 when `SR.S == 0`.
- **Transparent Translation (`TT0`/`TT1`) helper**:
  - `tt_match` checks `TTx[15]` (Enable), `TTx[31:24]` (Logical Address Base),
    `TTx[23:16]` (Logical Address Mask), and function-code base/mask
    (`TTx[6:4]`/`TTx[2:0]`).
- **Instruction & Data Cache Control (`CACR`)**:
  - `CACR` holds MC68030 data-cache control bits (`ED`, `FD`, `CD`, `CED`,
    `WA`, `DBE`) in addition to instruction-cache bits (`EI`, `FI`, `CI`,
    `CEI`, `IBE`).

## 3. Assumption Ledger

- `ASSUMPTION:` The on-chip 256-byte instruction cache and 256-byte data
  cache controlled by `CACR` are architecturally transparent on the
  functional transaction bus.
- `ASSUMPTION:` Multi-level page-table walks (`PTEST`/`PLOAD` and
  automatic ATC miss refills) are scoped out of this initial MC68030
  increment; `TC`, `SRP`, `CRP`, `TT0`, `TT1`, and `MMUSR` state plus
  `PMOVE` and `PFLUSHA` are fully implemented and verified.
- `ASSUMPTION:` `ipl_n` is tied inactive (`3'b111`).
