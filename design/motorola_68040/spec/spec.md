# Specification: Motorola MC68040

## 1. Overview

The **Motorola MC68040** (introduced **1990**) is Motorola's fourth-
generation 32-bit 68k microprocessor, integrating a pipelined 68k integer
core, dual 4 KB instruction and data caches, separate instruction and data
MMUs, a burst-capable `MOVE16` block transfer instruction, and an on-chip
IEEE 754 FPU (scoped out of this initial integer+MMU/cache-control
increment).

This design extends the repo's merged MC68030 core
(`design/motorola_68030/src/motorola_68030.sv`, PR #744, built on
MC68020 PR #734, MC68010 PR #732, and MC68000 PR #727 passing
1,000,058 / 1,000,060 SingleStepTests 680x0 vectors).

## 2. MC68040 Additions over MC68030

- **New `MOVEC` control registers** (replacing the 68030's `PMOVE`):
  - `TC` (`0x003`, 32-bit, reset `0`): Translation Control (`TC[15]` `E`, `TC[14]` `P`).
  - `ITT0` (`0x004`, 32-bit) / `ITT1` (`0x005`, 32-bit): Instruction Transparent Translation.
  - `DTT0` (`0x006`, 32-bit) / `DTT1` (`0x007`, 32-bit): Data Transparent Translation.
  - `MMUSR` (`0x805`, 32-bit): MMU Status Register.
  - `URP` (`0x806`, 32-bit): User Root Pointer.
  - `SRP` (`0x807`, 32-bit): Supervisor Root Pointer.
  - Retains `SFC` (`0x000`), `DFC` (`0x001`), `CACR` (`0x002`), `USP` (`0x800`), `VBR` (`0x801`), `MSP` (`0x803`), `ISP` (`0x804`).
  - `CAAR` (`0x802`) is removed on MC68040 and traps as Illegal Instruction (vector 4).
- **Cache control instructions** (Line-F `0xf400..0xf4ff`, privileged):
  - `CINVL` / `CINVP` / `CINVA` (`ir[15:8] == 8'hf4 && !ir[5]`): invalidates I-cache (`ir[7]`), D-cache (`ir[6]`), or both.
  - `CPUSHL` / `CPUSHP` / `CPUSHA` (`ir[15:8] == 8'hf4 && ir[5]`): pushes and invalidates I-cache (`ir[7]`), D-cache (`ir[6]`), or both.
  - Traps to vector 8 (Privilege Violation) when `SR.S == 0`.
  - Updates observable `icache_inv_cnt`, `dcache_inv_cnt`, `dcache_push_cnt` counters.
- **MMU flush instructions** (Line-F `0xf500..0xf51f`, privileged):
  - `PFLUSHN` / `PFLUSH` / `PFLUSHAN` / `PFLUSHA` (`ir[15:8] == 8'hf5 && ir[7:5] == 3'b000`).
  - Increments `atc_flush_cnt`; traps to vector 8 when `SR.S == 0`.
- **`MOVE16` instruction** (`ir[15:8] == 8'hf6`, unprivileged):
  - `(Ax)+, (Ay)+` (`ir[7:3] == 5'b00100`, ext `{1'b0, yyy, 12'h000}`): copies 16 bytes (four big-endian 32-bit longs), incrementing both `Ax` and `Ay` by 16.
  - `(Ax)+, (xxx).L` (`ir[7:3] == 5'b00000`): copies 16 bytes to absolute 32-bit address, incrementing `Ax` by 16.
  - `(xxx).L, (Ay)+` (`ir[7:3] == 5'b00001`): copies 16 bytes from absolute 32-bit address, incrementing `Ay` by 16.
  - `(Ax), (xxx).L` (`ir[7:3] == 5'b00010`) and `(xxx).L, (Ay)` (`ir[7:3] == 5'b00011`): non-incrementing variants.

## 3. Assumption Ledger

- `ASSUMPTION:` The on-chip 4 KB instruction and data caches are architecturally transparent on the functional transaction bus; `CINV*`/`CPUSH*` track invalidation/push counts.
- `ASSUMPTION:` The on-chip IEEE 754 FPU (`0xf200..0xf3ff`) is scoped out of this initial MC68040 increment and traps as Line-F (vector 11).
- `ASSUMPTION:` Multi-level page-table walks (`PTEST` and ATC miss refills) are scoped out; `TC`, `URP`, `SRP`, `ITT0/1`, `DTT0/1`, `MMUSR`, and `PFLUSH*` are implemented and verified.
- `ASSUMPTION:` `ipl_n` is tied inactive (`3'b111`).
