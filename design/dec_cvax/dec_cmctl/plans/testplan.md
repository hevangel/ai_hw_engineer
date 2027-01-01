# DEC CMCTL Test Plan

- Differential checks vs host SIMH `/usr/bin/vax` V3.8-1 (KA655):
  - `16m` configuration (`NUM_BANKS=4`): reset values, `CMCNF0..15` RW mask (`0x9FF00000`), `SIZ` sense (`0x17` for banks `0..3`, `0x00` for banks `4..15`), `CMERR` reset, `CMCSR` mask (`0x36FF`).
  - `64m` configuration (`NUM_BANKS=16`): `SIZ` sense (`0x17` for all 16 banks `0..15`, matching `16 × 4 MB = 64 MB`).
- Independent Python Hamming(38,32)+overall-parity ECC oracle:
  - 100 random words × 39 single-bit flips = 3,900 SBE correction checks + `CRD` + `crd_irq`.
  - 500 random 2-bit flips verifying `DBE`, `RDS`, `mem_err`, and fault address capture.
  - Diagnostic check-bit substitution (`CMCSR[12]=1`).
  - Partial-byte RMW on clean, SBE (corrects & writes back), and DBE (aborts writeback leaving DRAM unmodified).
  - Unmapped bank `nxm_err` assertion and `FRQ` double-error tracking.
