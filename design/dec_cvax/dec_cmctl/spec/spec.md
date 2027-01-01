# DEC CMCTL (`DC357` / `DC557`) Specification

## Overview

- **Part ID:** `DC357` (`78588-GA`, `21-25091-01`) / `DC557` (60 ns CMOS-2 shrink).
- **Erratum:** DEC *Digital Semiconductor Databook* 1987 Vol. 1 misprints `DC5003` (`78584-GA` DYRC) as `DC357`.
- **Modules:** `dec_cmctl_pkg` (`src/dec_cmctl_pkg.sv`), `dec_cmctl_ecc` (`src/dec_cmctl_ecc.sv`), `dec_cmctl` (`src/dec_cmctl.sv`).
- **Parameters:** `NUM_BANKS` (default `4` = 16 MB; `8` = 32 MB; `16` = 64 MB KA655 probe), `BANK_SIZE_CODE` (default `5'h17` = 4 MB bank).
- **Independent oracle:** Host SIMH `/usr/bin/vax` V3.8-1 (KA655) probed on `16m` and `64m` configurations for CSR behavior, plus an independent Python Hamming(38,32)+overall-parity (39,32) SEC-DED oracle for ECC data integrity.

## CSR Register Map (`30'h2008_0100..30'h2008_0144`)

| Address | Name | Reset | Semantics (SIMH KA655 Verified) |
|---:|---|---:|---|
| `0x20080100..0x2008013C` | `CMCNF0..15` | `32'h0000_0000` | RW mask `32'h9FF0_0000` (`ENB` bit 31 + bank base `[28:20]`). Writing bit 5 (`SIZ` sense) latches `BANK_SIZE_CODE` (`5'h17`) into `[4:0]` on populated banks (`i < NUM_BANKS`), `5'h00` on unpopulated banks. |
| `0x20080140` | `CMERR` | `32'h0000_0000` | Status/W1C: bit 31 `RDS` (DBE), bit 30 `FRQ` (multiple error), bit 29 `CRD` (SBE), bits `[28:9]` faulting page address `mem_addr[28:9]`. Writing 1 to `[31:29]` clears those flags. |
| `0x20080144` | `CMCSR` | `32'h0000_0000` | RW mask `32'h0000_36FF`. Bit 13 `CRD_IE`, bit 12 `DIAG_EN` (substitute `CMCSR[6:0]` as check bits on writes), bits `[6:0]` diagnostic check bits. |

## Memory Datapath & ECC Semantics

- **Bank decode:** Each enabled bank `i < NUM_BANKS` (`cmcnf[i][31] == 1`) maps a 4 MB window where `mem_addr[28:22] == cmcnf[i][26:20]`. Unmapped accesses assert `nxm_err = 1'b1`.
- **Full-word write (`mem_be == 4'hF`):** Encodes `mem_wdata` via `dec_cmctl_ecc` (or substitutes `cmcsr[6:0]` when `CMCSR[12]` diagnostic mode is enabled) and writes 39 bits `{chk[6:0], mem_wdata[31:0]}` to the backing DRAM port.
- **Read / partial-byte RMW:** Reads 39 bits from `dram_rdata` / `dram_rchk` and decodes via `dec_cmctl_ecc`:
  - **Clean (`!sbe && !dbe`):** Returns `dec_data_out`; partial-byte RMW merges bytes, re-encodes, and writes back.
  - **SBE (`sbe`):** Returns corrected `dec_data_out`, sets `CMERR[29]` (`CRD`) and captures `CMERR[28:9] = mem_addr[28:9]`; sets `CMERR[30]` (`FRQ`) if an error was already pending; asserts `crd_irq` when `CMCSR[13]` is set. Partial-byte RMW merges into corrected data, re-encodes, and writes back.
  - **DBE (`dbe`):** Sets `CMERR[31]` (`RDS`), asserts `mem_err = 1'b1`, captures `CMERR[28:9] = mem_addr[28:9]`, sets `CMERR[30]` (`FRQ`) if an error was already pending, and **aborts writeback** on partial-byte RMW so uncorrectable data is not silently re-encoded as clean.

## Assumptions & Limitations

- `ASSUMPTION:` Uses a standard systematic Hamming(38,32)+overall-parity (39,32) SEC-DED check-bit matrix. SIMH models CMCTL CSRs without physical ECC bit arrays, and exact proprietary XOR permutations inside DC357/DC557 silicon are not pinned by the emulator.
- `ASSUMPTION:` Bank decode treats `cmcnf[i][26:20]` as the 4 MB base selector (`mem_addr[28:22]`), matching a 4 MB-per-bank model (`BANK_SIZE_CODE = 5'h17`).
- DRAM refresh timers, RAS/CAS analog strobes, and multi-beat CDAL burst packing are abstracted to a synchronous single-cycle 39-bit backing DRAM port.
