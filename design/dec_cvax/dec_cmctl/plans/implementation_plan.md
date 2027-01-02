# DEC CMCTL Implementation Plan

1. Define CMCTL register addresses, masks, and Hamming(38,32)+overall-parity data position mapping in `src/dec_cmctl_pkg.sv`.
2. Implement combinational 39-bit SEC-DED encoder/decoder in `src/dec_cmctl_ecc.sv`.
3. Implement `src/dec_cmctl.sv` with 16 `CMCNF` registers (parameterized populated `NUM_BANKS` and `BANK_SIZE_CODE`), `CMERR`, `CMCSR`, bank decode with `nxm_err`, full-word writes with diagnostic check-bit override, reads with SBE correction/CRD IRQ and DBE `RDS`/`mem_err`, and partial-byte RMW aborting writeback on DBE.
4. Verify with Verilator `-Wall`, SymbiYosys `read_slang` (exhaustive ECC prove + controller BMC/cover), SIMH `/usr/bin/vax` V3.8-1 (`16m` & `64m`) + Python ECC oracle, and Yosys 0.71 `read_slang`.
