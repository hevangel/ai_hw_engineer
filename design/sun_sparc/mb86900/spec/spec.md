# Fujitsu MB86900 — SPARC V7 Integer Unit Specification

- **Chip**: Fujitsu MB86900 (first SPARC V7 integer unit, 1986 silicon / 1987 Sun-4 launch)
- **Family issue**: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642)
- **Member issue**: [#646](https://github.com/hevangel/ai_hw_engineer/issues/646)
- **Primary references**:
  - Sun Microsystems, *The SPARC Architecture Manual, Version 7* (1987)
  - SPARC International, *The SPARC Architecture Manual, Version 8* (1992, `sam.pdf` / `sparcv8.pdf`)

## 1. Architectural Scope

This model implements the synthesizable 32-bit **SPARC V7 Integer Unit (IU)** core of the Fujitsu MB86900 on a clean synchronous transaction bus exposing address (`bus_addr[31:0]`), ASI (`bus_asi[7:0]`), write data (`bus_wdata[31:0]`), byte enables (`bus_be[3:0]`), write/lock flags, read data (`bus_rdata[31:0]`), request/ready handshake, and interrupt lines (`irl[3:0]`).

### Out of scope
- MB86910 Floating-Point Controller and Weitek WTL1164/WTL1165 FPU (`EF=0` / FPU-disabled trap on FPops when not present; `CPop` raises `cp_disabled` when `EC=0`).
- External Sun-4 MMU, cache, VME/SBus controllers, or electrical pin timings.
- SPARC V8-only instructions (`UMUL`, `SMUL`, `UDIV`, `SDIV`, `MULcc`/`DIVcc`, `FLUSH` semantics beyond nop/unimpl, `STBAR` beyond nop).

## 2. Programmer's Model & Parameters

- `NWINDOWS = 7` (MB86900 default; parameterizable 2..32).
- **General-purpose registers** (`%r0`–`%r31`):
  - `%r0` (`%g0`): hardwired to `0x0000_0000`; writes are discarded.
  - `%r1`–`%r7` (`%g1`–`%g7`): global registers.
  - `%r8`–`%r15` (`%o0`–`%o7`): out registers of current window (`CWP`).
  - `%r16`–`%r23` (`%l0`–`%l7`): local registers of current window (`CWP`).
  - `%r24`–`%r31` (`%i0`–`%i7`): in registers of current window (`CWP`), aliased to `%o0`–`%o7` of `(CWP + 1) mod NWINDOWS`.
  - Total physical registers: `8 + NWINDOWS * 16 = 120` 32-bit registers.
- **Control/Status registers**:
  - `PC` (32-bit, word-aligned `[1:0] == 2'b00`)
  - `nPC` (32-bit, word-aligned `[1:0] == 2'b00`)
  - `Y` (32-bit, used by `MULSCC`, `RDY`, `WRY`)
  - `PSR` (Processor State Register):
    - `[31:28]` `impl` = `4'h0` (Fujitsu, read-only)
    - `[27:24]` `ver` = `4'h0` (MB86900, read-only)
    - `[23:20]` `icc` = `{N, Z, V, C}`
    - `[19:14]` reserved (reads as 0)
    - `[13]` `EC` (Enable Coprocessor)
    - `[12]` `EF` (Enable Floating-Point)
    - `[11:8]` `PIL` (Processor Interrupt Level)
    - `[7]` `S` (Supervisor mode)
    - `[6]` `PS` (Previous Supervisor mode)
    - `[5]` `ET` (Enable Traps)
    - `[4:0]` `CWP` (Current Window Pointer, `0..NWINDOWS-1`)
  - `WIM` (Window Invalid Mask, `[NWINDOWS-1:0]` active, upper bits read as 0)
  - `TBR` (Trap Base Register):
    - `[31:12]` `TBA` (Trap Base Address, writable)
    - `[11:4]` `tt` (Trap Type, set on trap)
    - `[3:0]` zero (read-only)

## 3. Endianness & ASI Convention

SPARC V7 is strictly **big-endian**:
- Byte address `addr[1:0] == 2'b00` maps to MSB byte `[31:24]` (`bus_be = 4'b1000`).
- Byte address `addr[1:0] == 2'b11` maps to LSB byte `[7:0]` (`bus_be = 4'b0001`).
- Halfword `addr[1] == 0` maps to `[31:16]` (`bus_be = 4'b1100`); `addr[1] == 1` maps to `[15:0]` (`bus_be = 4'b0011`).
- Default ASIs:
  - `8'h08`: User instruction
  - `8'h09`: Supervisor instruction
  - `8'h0A`: User data
  - `8'h0B`: Supervisor data
- Alternate-space instructions (`LDA`, `STA`, etc.) are privileged (`S == 1`) and use the instruction's `asi[7:0]` field directly.

## 4. Instruction Set (SPARC V7)

### Format 1 (`op == 2'b01`)
- `CALL disp30`: `%o7 <= PC; nPC <= PC + signext32({disp30, 2'b00})` (delayed branch).

### Format 2 (`op == 2'b00`)
- `op2 == 3'b000`: `UNIMP` → `illegal_instruction` trap (`tt = 8'h02`).
- `op2 == 3'b010`: `Bicc` (with annul bit `a` and `cond[3:0]`, `disp22`).
  - `cond` evaluates `icc` (`BA`, `BN`, `BNE`, `BE`, `BG`, `BLE`, `BGE`, `BL`, `BGU`, `BLEU`, `BCC`, `BCS`, `BPOS`, `BNEG`, `BVC`, `BVS`).
  - `BA,a`: unconditional branch, **annuls** the delay slot.
  - `BN,a`: never taken, **annuls** the delay slot.
  - Other `Bicc,a`: if **not taken**, annuls the delay slot; if taken, executes delay slot.
- `op2 == 3'b100`: `SETHI imm22, rd`: `rd <= {imm22, 10'b0}` (note `SETHI 0, %g0` is canonical `NOP`).
- `op2 == 3'b110`: `FBfcc` → raises `fp_disabled` (`tt = 8'h04`) when `EF == 0` (no FPU attached).
- `op2 == 3'b111`: `CBccc` → raises `cp_disabled` (`tt = 8'h24`) when `EC == 0`.

### Format 3 — ALU / Control (`op == 2'b10`)
- Arithmetic & Logical (`op3` with `i=0` reg or `i=1` `simm13`):
  - `ADD`, `ADDcc`, `ADDX`, `ADDXcc`
  - `SUB`, `SUBcc`, `SUBX`, `SUBXcc`
  - `AND`, `ANDcc`, `ANDN`, `ANDNcc`
  - `OR`, `ORcc`, `ORN`, `ORNcc`
  - `XOR`, `XORcc`, `XNOR`, `XNORcc`
  - `TADDcc`, `TADDccTV`, `TSUBcc`, `TSUBccTV` (tagged add/sub: sets `V` if `rs1[1:0] != 0 || rs2[1:0] != 0` or signed overflow; `*TV` traps with `tag_overflow`, `tt = 8'h0A` and does not write `rd` or `icc` when overflow occurs).
  - `MULSCC` (one step of signed 32×32 multiply using `Y[0]`, `N^V`, and shifting `Y` right).
  - `SLL`, `SRL`, `SRA` (shift count is lower 5 bits of `rs2_or_imm`).
- Register window & control:
  - `SAVE`: computes `new_cwp = (CWP == 0) ? NWINDOWS-1 : CWP-1`. If `WIM[new_cwp]`, traps `window_overflow` (`tt = 8'h05`). Otherwise computes `result = rs1 + rs2_or_imm` using **old** window, switches `CWP <= new_cwp`, writes `rd <= result` in **new** window.
  - `RESTORE`: computes `new_cwp = (CWP == NWINDOWS-1) ? 0 : CWP+1`. If `WIM[new_cwp]`, traps `window_underflow` (`tt = 8'h06`). Otherwise computes `result = rs1 + rs2_or_imm` using **old** window, switches `CWP <= new_cwp`, writes `rd <= result` in **new** window.
  - `JMPL`: checks word alignment of target; writes `%rd <= PC` (saves old PC); sets `nPC <= target`.
  - `RETT`: privileged (`S==1`), traps `privileged_instruction` if `S==0`, `illegal_instruction` if `ET==1` (when returning with traps already enabled — simplified per V7/V8), `window_underflow` if `WIM[(CWP+1) mod NWINDOWS]`. Restores `S <= PS`, `ET <= 1`, increments `CWP`, and jumps to `target`.
  - `Ticc`: traps with `tt = 8'h80 | (trap_num[6:0])` if `cond` holds.
- Special registers:
  - `RDY`, `WRY` (`Y <= rs1 ^ op2`)
  - `RDPSR`, `WRPSR` (privileged; `WRPSR` preserves read-only `impl`/`ver`)
  - `RDWIM`, `WRWIM` (privileged; masks to `NWINDOWS` bits)
  - `RDTBR`, `WRTBR` (privileged; updates `TBA[31:12]`, preserves `tt`)
- `FPOP1`/`FPOP2` (`op3 = 6'h34`, `6'h35`): raise `fp_disabled` (`tt = 8'h04`).
- `CPOP1`/`CPOP2` (`op3 = 6'h36`, `6'h37`): raise `cp_disabled` (`tt = 8'h24`).

### Format 3 — Load / Store (`op == 2'b11`)
- Loads: `LD`, `LDUB`, `LDSB`, `LDUH`, `LDSH`, `LDD` (plus alternate-space `LDA`, `LDUBA`, `LDSBA`, `LDUHA`, `LDSHA`, `LDDA` requiring `S==1`).
- Stores: `ST`, `STB`, `STH`, `STD` (plus alternate-space `STA`, `STBA`, `STHA`, `STDA` requiring `S==1`).
- Atomic: `LDSTUB` / `LDSTUBA` (reads byte, writes `0xFF`), `SWAP` / `SWAPA` (reads word, writes old `rd`).
- Alignment traps: `mem_address_not_aligned` (`tt = 8'h07`) for misaligned halfword (`addr[0]!=0`), word (`addr[1:0]!=0`), or doubleword (`addr[2:0]!=0`).
- Doubleword register alignment: `rd[0] != 0` on `LDD`/`STD` traps `illegal_instruction` (`tt = 8'h02`).

## 5. Reset and Trap Entry

- **Reset (`rst_n == 0`)**:
  - `PC <= 32'h0000_0000`, `nPC <= 32'h0000_0004`
  - `PSR <= {4'h0 /*impl*/, 4'h0 /*ver*/, 4'h0 /*icc*/, 6'h0, 1'b0 /*EC*/, 1'b0 /*EF*/, 4'h0 /*PIL*/, 1'b1 /*S*/, 1'b0 /*PS*/, 1'b0 /*ET*/, 5'h0 /*CWP*/}`
  - `WIM <= '0`, `TBR <= '0`, `Y <= '0`, `annul <= 1'b0`
- **Trap entry** (when `ET == 1`, or synchronous unrecoverable halt when `ET == 0` sets `error_mode = 1`):
  - `ET <= 0`, `PS <= S`, `S <= 1`
  - `new_cwp = (CWP == 0) ? NWINDOWS-1 : CWP-1`; `CWP <= new_cwp`
  - `%r17` (`%l1` of new window) `<= PC`
  - `%r18` (`%l2` of new window) `<= nPC`
  - `TBR[11:4] <= tt`
  - `PC <= {TBR[31:12], tt, 4'b0000}`
  - `nPC <= {TBR[31:12], tt, 4'b0000} + 32'd4`
  - `annul <= 1'b0`
- **External interrupts (`irl[3:0]`)**:
  - Sampled when `ET == 1` and `(irl == 4'hF || irl > PSR.PIL)`.
  - Enters trap with `tt = 8'h10 | {4'b0, irl}` (`0x11`–`0x1F`).

## 6. Assumption Ledger

- **ASSUMPTION-01 (`error_mode`)**: If a synchronous trap occurs while `ET == 0`, SPARC V7/V8 places the processor in `error_mode` and halts instruction fetch until reset. Implemented as a sticky `error_mode` output flag.
- **ASSUMPTION-02 (Bus model)**: The MB86900 core uses a multi-cycle synchronous request/ready handshake (`FETCH` → `EXEC` → optional `MEM1`/`MEM2`) rather than modeling the exact 4-stage pipeline bypass/interlock timing of the 1986 Fujitsu gate array. Architectural state transitions (`PC`, `nPC`, delay slot, annul, register windows, `PSR`, `WIM`, `TBR`, `Y`, memory transactions) match the SPARC V7 ISA exactly.
- **ASSUMPTION-03 (Doubleword/Atomic bus split)**: `LDD`/`STD` perform two sequential 32-bit big-endian transfers (`addr` and `addr+4`). `SWAP` and `LDSTUB` perform a read cycle followed by a write cycle with `bus_lock` asserted across both cycles.
- **ASSUMPTION-04 (`WRPSR` invalid CWP)**: Writing `CWP >= NWINDOWS` via `WRPSR` raises `illegal_instruction` (`tt = 8'h02`) per SPARC V8 Appendix B implementation guidance; wait — actually SPARC V8 states `WRPSR` with `new_CWP >= NWINDOWS` causes an `illegal_instruction` trap. Our RTL and oracle both match this exact rule.
- **ASSUMPTION-05 (`Ticc` with `i=0` vs `i=1`)**: `trap_num` is `(rs1 + (i ? signext(imm7) : rs2)) & 7'h7F`, matching SPARC V7/V8 `Ticc` definition.
