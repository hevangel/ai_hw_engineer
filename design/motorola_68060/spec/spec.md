# Motorola MC68060 Specification

## Overview
- **Device:** Motorola MC68060 (32-bit superscalar CISC microprocessor, M68060 family)
- **Introduced:** 1994 (sources agree on 1994; exact announcement/volume-shipment month varies by source and is not guessed)
- **Baseline:** Derived from `design/motorola_68040/src/motorola_68040.sv` (functional 32-bit transaction-bus recreation).

## MC68060 Architectural Delta (from MC68040)
1. **New `MOVEC` Control Registers**
   - `PCR` (`0x808`): Processor Configuration Register.
     - Reset value: `32'h0430_0100` (`ID = 0x0430` for MC68060, `REV = 0x01`, control bits `[7:0] = 0`).
     - `[31:8]` are read-only; writes preserve `[31:8]` and update `[7:0] & 8'h83` (`EDP` bit 7, `DFP` bit 1, `ESS` bit 0).
   - `BUSCR` (`0x008`): Bus Control Register (32-bit supervisor read/write, reset `0`).
2. **Removed `MOVEC` Control Registers**
   - `CAAR` (`0x802`) — already removed in MC68040; raises Illegal Instruction (vector 4).
   - `MSP` (`0x803`) — removed on MC68060 (single supervisor stack pointer `SSP`); raises Illegal Instruction (vector 4).
   - `ISP` (`0x804`) — removed on MC68060; raises Illegal Instruction (vector 4).
   - `MMUSR` (`0x805`) — removed on MC68060; raises Illegal Instruction (vector 4).
3. **Privileged `PLPAR` / `PLPAW`**
   - Encodings: `PLPAW (An)` = `0xf588..0xf58f` (`1111 0101 1000 1rrr`), `PLPAR (An)` = `0xf5c8..0xf5cf` (`1111 0101 1100 1rrr`).
   - User mode raises Privilege Violation (vector 8).
   - Supervisor mode increments `plpa_cnt` and performs identity translation in the flat memory model (`An` unchanged).
4. **Privileged `LPSTOP #imm16`**
   - Encoding: `0xf800`, extension word `0x01c0`, followed by 16-bit immediate SR value.
   - User mode raises Privilege Violation (vector 8).
   - Extension word other than `0x01c0` raises Illegal Instruction (vector 4).
   - Valid `LPSTOP` loads `SR <= imm16 & SR_MASK & 16'hefff` (forcing `M` bit 12 to 0 on MC68060) and latches `lpstop_q <= 1'b1`.
5. **Retained MC68040 Instructions**
   - `CINV*` / `CPUSH*` (`0xf400..0xf4ff`), `PFLUSH*` (`0xf500..0xf51f`), `MOVE16` (`0xf600..0xf627`).
   - Unimplemented FPU Line-F (`0xf200..0xf3ff`) traps to vector 11.

## Assumption Ledger
- `ASSUMPTION`: Flat physical memory model (no hardware page-table walker / ATC refill); `PLPAR`/`PLPAW` perform identity translation and increment `plpa_cnt`.
- `ASSUMPTION`: `PCR` resets to `32'h0430_0100` (MC68060 full-part ID, rev 1); writable mask is `8'h83` (`EDP`/`DFP`/`ESS`).
- `ASSUMPTION`: `LPSTOP` latches `lpstop_q` and retires via `S_FINISH` so the single-instruction transaction-bus testbench can inspect `SR` and `lpstop_q`; interrupt wake-up power gating is out of scope.
- `ASSUMPTION`: No superscalar dual-issue pipeline or branch cache; single-instruction functional retirement contract matches MC68000–MC68040.
- `ASSUMPTION`: M68060SP-trapped integer instructions (e.g. `MOVEP`, 64-bit `MULU.L`/`DIVU.L`) retain their MC68040 functional behavior unless specified otherwise in follow-up work.

## Sources
- Motorola *M68060 User's Manual* (MC68060UM/AD)
- Motorola *M68000 Family Programmer's Reference Manual* (M68000PM/AD)
