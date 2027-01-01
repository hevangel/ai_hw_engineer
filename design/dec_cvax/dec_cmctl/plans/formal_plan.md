# DEC CMCTL Formal Plan

- `ecc_prove` (`mode bmc`, depth 1, `smtbmc yices`) & `ecc_cover` (`mode cover`, depth 1, `smtbmc yices`) on `dec_cmctl_ecc`:
  - Exhaustively prove 0-bit flips return clean exact data, any 1-bit flip across all 39 bits (32 data + 7 check) asserts `sbe && !dbe` and recovers exact data, and any 2-bit flip across all 39 bits asserts `dbe && !sbe`.
- `cmctl_bmc` (`mode bmc`, depth 6, `smtbmc yices`) & `cmctl_cover` (`mode cover`, depth 8, `smtbmc z3`) on `dec_cmctl #(.NUM_BANKS(4))`:
  - Verify `CMCNF` reserved bits remain zero, `SIZ` sense returns `BANK_SIZE_CODE` on populated banks and `0` on unpopulated banks, `CMCSR` mask `0x36FF`, `CMERR` W1C behavior, DBE aborts `dram_wr` on partial-byte RMW, and `nxm_err` suppresses `dram_wr`.
  - Cover SBE correction + `crd_irq`, DBE `RDS` + RMW abort, `FRQ` multiple-error flag, diagnostic check-bit write, and `nxm_err`.
