# Specification: Motorola MC68020

## 1. Overview

The **Motorola MC68020** (announced **1984**) is Motorola's first full
32-bit 68k microprocessor: a full 32-bit address bus (4 GiB), Master and
Interrupt stack pointer banking (`MSP`/`ISP`/`USP`), cache control
registers (`CACR`/`CAAR`), scaled index addressing (`*1`/`*2`/`*4`/`*8`),
32-bit branch displacements (`Bcc.L`/`BRA.L`/`BSR.L`), `EXTB.L`, `LINK.L`,
and 32-bit multiply/divide (`MULU.L`/`MULS.L`/`DIVU.L`/`DIVS.L`, including
64-bit products and dividends).

This design extends the repo's MC68010 core
(`design/motorola_68010/src/motorola_68010.sv`, PR #732, built on the
verified MC68000 core, PR #727, passing 1,000,058 / 1,000,060
SingleStepTests 680x0 vectors).

## 2. MC68020 Additions over MC68010

- **32-bit address bus**: `bus_addr[31:0]`.
- **Supervisor stack banking (`SR.M` = bit 12)**:
  - `SR_MASK = 16'hf71f` (adds `T0` = bit 14 and `M` = bit 12).
  - `A7` selects `MSP` when `SR.S == 1 && SR.M == 1`, `ISP` (`ssp`) when
    `SR.S == 1 && SR.M == 0`, and `USP` when `SR.S == 0`.
- **New `MOVEC` control registers**:
  - `CACR` (`0x002`, 32-bit)
  - `CAAR` (`0x802`, 32-bit)
  - `MSP` (`0x803`, 32-bit)
  - `ISP` (`0x804`, 32-bit)
  - Retains `SFC` (`0x000`), `DFC` (`0x001`), `USP` (`0x800`), `VBR` (`0x801`).
- **Scaled brief-extension indexing**:
  - `ext[10:9]` scales `Xn` left by `0`, `1`, `2`, or `3` (`*1`, `*2`, `*4`, `*8`)
    for both `(d8, An, Xn*scale)` and `(d8, PC, Xn*scale)`.
- **Long branches (`Bcc.L`/`BRA.L`/`BSR.L`)**:
  - `ir[7:0] == 8'hff` fetches a 32-bit signed displacement and branches
    relative to `op_pc + 2`.
- **`EXTB.L Dn`** (`0100_1001_1100_0nnn`):
  - Sign-extends `Dn[7:0]` to 32 bits; updates `N`, `Z`, clears `V`, `C`.
- **`LINK.L An, #d32`** (`0100_1000_0000_1nnn`):
  - Pushes `An` onto the active stack, sets `An <- SP`, adds signed `d32`
    to `SP`.
- **32-bit `MULU.L` / `MULS.L`** (`0100_1100_00_eeeeee` + ext word):
  - `ext[11] = 0`: unsigned, `ext[11] = 1`: signed.
  - `ext[10] = 0`: 32×32 → 32-bit in `Dl` (`ext[14:12]`); `V=1` if upper
    32 bits overflow.
  - `ext[10] = 1`: 32×32 → 64-bit in `Dh:Dl` (`Dh = ext[2:0]`, `Dl = ext[14:12]`);
    `V=0`.
- **32-bit `DIVU.L` / `DIVS.L`** (`0100_1100_01_eeeeee` + ext word):
  - `ext[11] = 0`: unsigned, `ext[11] = 1`: signed.
  - `ext[10] = 0`: 32/32 → quotient in `Dq` (`ext[14:12]`), remainder in
    `Dr` (`ext[2:0]`).
  - `ext[10] = 1`: 64/32 (`Dr:Dq` dividend) → quotient in `Dq`, remainder
    in `Dr`.
  - Divide-by-zero traps to vector 5 via `VBR`; overflow sets `V=1`,
    clears `C`.

## 3. Assumption Ledger

- `ASSUMPTION:` The 256-byte on-chip instruction cache controlled by
  `CACR`/`CAAR` is architecturally transparent on the functional
  transaction bus; `CACR`/`CAAR` state is preserved and accessible via
  `MOVEC`.
- `ASSUMPTION:` Full-format indexed/memory-indirect extension words
  (`ext[8]=1`), bit-field ops (`BF*`), `CALLM`/`RTM`, `CAS`/`CAS2`,
  `CHK2`/`CMP2`, and coprocessor `cp*` instructions are scoped out of
  this initial MC68020 increment.
- `ASSUMPTION:` `ipl_n` is tied inactive (`3'b111`).
