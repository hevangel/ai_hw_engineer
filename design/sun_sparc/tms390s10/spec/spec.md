# microSPARC (TI TMS390S10 / Tsunami) — Specification

- **Chip**: Texas Instruments TMS390S10 (pre-production TMX390S10, Sun STP1010 / STP1010TAB-50, codename Tsunami, 1992)
- **Family issue**: [#642](https://github.com/hevangel/ai_hw_engineer/issues/642)
- **Member issue**: [#651](https://github.com/hevangel/ai_hw_engineer/issues/651)
- **Primary references**:
  - SPARC International, *The SPARC Architecture Manual, Version 8* (1992, incl. Appendix H Reference MMU)
  - Linux `arch/sparc/include/asm/tsunami.h` & `arch/sparc/kernel/cpu.c`
  - NetBSD `sys/arch/sparc/sparc/cpu.c`
  - QEMU `target/sparc/cpu.c`, `target/sparc/mmu_helper.c`, `target/sparc/int32_helper.c`

## 1. Architectural Scope

This specification defines the synthesizable M1 architectural RTL model of the **TI TMS390S10 (microSPARC / Tsunami)**:
1. Full 32-bit **SPARC V8 Integer Unit (IU)** with `NWINDOWS = 7` (120 physical 32-bit registers), `PSR.impl = 4'h4`, `PSR.ver = 4'h1`.
2. Integrated **Tsunami SPARC Reference MMU (SRMMU)** with 64 contexts, 3-level Context→L1→L2→L3 hardware page-table walker (16 MB, 256 KB, and 4 KB pages), Table H-6 permission checks, `R`/`M` bit writeback, `SFSR`/`SFAR` fault reporting, `MCR.NF` No-Fault data mode, `ASI 0x03` Flush/Probe, `ASI 0x04` MMU registers, `ASI 0x20` Bypass, and `ASI 0x36`/`0x37` cache flash-clear ASIs.
3. Synchronous big-endian physical transaction bus (`bus_req`, `bus_we`, `bus_lock`, `bus_asi`, `bus_addr`, `bus_wdata`, `bus_be`, `bus_ready`, `bus_rdata`, `bus_err`) and external interrupt input `irl[3:0]`.

### Out of scope
- Integrated Meiko-licensed FPU (`FSR.ver = 4`); FP instructions raise `TT_FP_DISABLED` (`8'h04`).
- Physical 4 KB I-cache and 2 KB write-through D-cache data/tag arrays (`MCR.IE`/`DE` are stored; `ASI 0x36`/`0x37` complete as architectural flash-clear no-ops).
- DRAM controller, SBus interface/DVMA, JTAG, 5-stage pipeline timing, electrical voltages, and 288-pin TAB package timing.

## 2. Programmer's Model

- `NWINDOWS = 7` (`NUM_REGS = 8 + 7 * 16 = 120` 32-bit registers, parameterizable 3..32).
- `%r0` (`%g0`) hardwired to `0`; `%r1`–`%r7` globals; `%r8`–`%r15` outs; `%r16`–`%r23` locals; `%r24`–`%r31` ins (aliased to outs of `(CWP + 1) mod NWINDOWS`).
- **`PSR`** (reset value `32'h4100_0080`):
  - `[31:28]` `impl = 4'h4` (Texas Instruments, RO)
  - `[27:24]` `ver  = 4'h1` (microSPARC / Tsunami, RO)
  - `[23:20]` `icc = {N, Z, V, C}`
  - `[19:14]` reserved (0)
  - `[13]` `EC`, `[12]` `EF`, `[11:8]` `PIL`, `[7]` `S` (reset `1`), `[6]` `PS` (reset `0`), `[5]` `ET` (reset `0`), `[4:0]` `CWP` (reset `0`).
- **`WIM`**: `[NWINDOWS-1:0]` active (upper bits read as `0`).
- **`TBR`**: `{TBA[31:12], tt[11:4], 4'b0000}`.
- **`Y`**: 32-bit multiply/divide upper-half register.
- **`PC`**, **`nPC`**: word-aligned 32-bit program counters (reset `0x0000_0000`, `0x0000_0004`).

## 3. SPARC V8 Integer Instructions

Includes all SPARC V7 instructions (`CALL`, `Bicc` w/ annul, `SETHI`/`NOP`, `ADD`/`ADDcc`/`ADDX`/`ADDXcc`, `SUB`/`SUBcc`/`SUBX`/`SUBXcc`, `AND`/`ANDcc`/`ANDN`/`ANDNcc`, `OR`/`ORcc`/`ORN`/`ORNcc`, `XOR`/`XORcc`/`XNOR`/`XNORcc`, `TADDcc`/`TSUBcc`/`TADDccTV`/`TSUBccTV`, `MULSCC`, `SLL`/`SRL`/`SRA`, `SAVE`, `RESTORE`, `JMPL`, `RETT`, `Ticc`, `RDPSR`/`WRPSR`, `RDWIM`/`WRWIM`, `RDTBR`/`WRTBR`, `LD`/`LDUB`/`LDSB`/`LDUH`/`LDSH`/`LDD`, `ST`/`STB`/`STH`/`STD`, `LDSTUB`, `SWAP`, and alternate-ASI forms) plus SPARC V8 additions:

### 3.1 Hardware Multiply (`UMUL`, `UMULcc`, `SMUL`, `SMULcc`)
- `op = 2'b10`, `op3`: `0x0A` (`UMUL`), `0x1A` (`UMULcc`), `0x0B` (`SMUL`), `0x1B` (`SMULcc`).
- Computes full 64-bit unsigned (`UMUL*`) or signed (`SMUL*`) product of `rs1` and `rs2_or_simm13`.
- Writes upper 32 bits to `Y` and lower 32 bits to `rd`.
- `*cc` forms update `icc = {result[31], result == 32'd0, 1'b0, 1'b0}` (`V` and `C` cleared per SPARC V8 Manual B.18/B.19).

### 3.2 Hardware Divide (`UDIV`, `UDIVcc`, `SDIV`, `SDIVcc`)
- `op = 2'b10`, `op3`: `0x0E` (`UDIV`), `0x1E` (`UDIVcc`), `0x0F` (`SDIV`), `0x1F` (`SDIVcc`).
- Dividend is 64-bit `{Y, rs1}`; divisor is 32-bit `rs2_or_simm13`.
- If `divisor == 0`: raises `TT_DIV_ZERO` (`8'h2A`) without modifying `rd`, `Y`, or `icc`.
- `Y` is **never** modified by `UDIV`/`SDIV`.
- Overflow saturation per SPARC V8 Manual B.20/B.21:
  - `UDIV`/`UDIVcc`: if exact unsigned quotient `> 0xFFFF_FFFF`, `result = 0xFFFF_FFFF`, `ovf = 1`.
  - `SDIV`/`SDIVcc`: if exact signed quotient `> +0x7FFF_FFFF`, `result = 0x7FFF_FFFF`, `ovf = 1`; if `< -0x8000_0000`, `result = 0x8000_0000`, `ovf = 1`; if exact `-0x8000_0000`, `result = 0x8000_0000`, `ovf = 0`.
- `*cc` forms update `icc = {result[31], result == 32'd0, ovf, 1'b0}` (`C` cleared).

### 3.3 `RDASR` / `RDY` / `STBAR`, `WRASR` / `WRY`, and `FLUSH`
- `op = 2'b10, op3 = 6'h28`:
  - `rs1 == 5'd0`: `RDY` (`rd <= Y`).
  - `rs1 == 5'd15`: `STBAR` (store barrier no-op on strongly ordered bus; does not write `rd`).
  - Any other `rs1`: `TT_ILLEGAL_INST` (`8'h02`).
- `op = 2'b10, op3 = 6'h30`:
  - `rd == 5'd0`: `WRY` (`Y <= rs1 ^ op2_val`).
  - Any other `rd`: `TT_ILLEGAL_INST` (`8'h02`).
- `op = 2'b10, op3 = 6'h3B`: `FLUSH` (instruction-cache sync no-op).

## 4. Tsunami SRMMU Specification

### 4.1 ASI Map (Supervisor-only for alternate ASIs)
| ASI | Name | Behavior |
| --- | --- | --- |
| `0x03` | `ASI_M_FLUSH_PROBE` | `STA` = TLB flush (no-op, no cached TLB). `LDA` = hardware SRMMU probe walk for `VA[31:12]` and type `VA[11:8]` (`0`/`4`=entire, `1`=L2, `2`=L1, `3`=L0); returns descriptor or `0`. |
| `0x04` | `ASI_M_MMUREGS` | Tsunami SRMMU internal registers (see §4.2). |
| `0x08` | `ASI_USER_INST` | User instruction fetch (translated when `MCR.ME == 1`). |
| `0x09` | `ASI_SUPER_INST` | Supervisor instruction fetch (translated when `MCR.ME == 1`). |
| `0x0A` | `ASI_USER_DATA` | User data access (translated when `MCR.ME == 1`). |
| `0x0B` | `ASI_SUPER_DATA` | Supervisor data access (translated when `MCR.ME == 1`). |
| `0x20` | `ASI_M_BYPASS` | Direct physical memory access (bypasses SRMMU even when `MCR.ME == 1`). |
| `0x36` | `ASI_M_IC_FLCLEAR` | Tsunami I-cache flash clear (`STA`, privileged, completes cleanly). |
| `0x37` | `ASI_M_DC_FLCLEAR` | Tsunami D-cache flash clear (`STA`, privileged, completes cleanly). |

### 4.2 Tsunami SRMMU Registers (`ASI 0x04`, decoded by `addr[12:8]`)
| Offset (`addr[12:0]`) | Register | Reset | Read / Write Behavior |
| --- | --- | --- | --- |
| `0x000` | `MCR` | `0x4100_0000` | `[31:24]` `impl/ver = 8'h41` (RO); `[23:0]` RW (bit 0 `ME`, bit 1 `NF`, bit 8 `DE`, bit 9 `IE`, bit 10–11 `RC`, bit 12 `PE`, bit 15 `ALC`, bit 16 `ITD`, bit 17 `PC`, bit 20 `MV`, bit 21 `DV`, bit 22 `AV`, bit 23 `SW`). |
| `0x100` | `CTPR` | `0x0000_0000` | Masked with `0x007F_FFF0` (Context Table Pointer Register). |
| `0x200` | `CTXR` | `0x0000_0000` | Masked with `0x0000_003F` (64 contexts). |
| `0x300` | `SFSR` | `0x0000_0000` | Read returns `SFSR` and **clears it to 0**. Writes ignored. |
| `0x400` | `SFAR` | `0x0000_0000` | Read returns faulting VA; writes ignored. |
| `0x1000` | `TRCR` | `0x0000_0000` | Masked with `0x0000_003F` (TLB Replacement Control Register). |
| `0x1300` | `SFSR` (diag) | `0x0000_0000` | Read returns `SFSR` without clearing; write updates `SFSR & 0x0001_6FFF`. |
| `0x1400` | `SFAR` (diag) | `0x0000_0000` | Read/write `SFAR`. |

### 4.3 3-Level Page-Table Walk & Permissions
When `MCR.ME == 1` and accessing `ASI 0x08..0x0B`:
- **L0 (Context Table)**: `pa = ({8'h0, CTPR[22:4], 4'b0} << 4) + (CTXR << 2)` → wait: using exact SRMMU formula `pa = (CTPR << 4) + (CTXR << 2)` (32-bit physical address truncated from 36-bit PFN space).
  - `ET == 0`: Invalid fault (`L=0, FT=1`). `ET == 2` or `3`: Translation fault (`L=0, FT=4`). `ET == 1`: proceed to L1.
- **L1 (Region, 16 MB page if `ET==2`)**: `pa = ((ptd & ~3) << 4) + ((VA[31:24]) << 2)`.
- **L2 (Segment, 256 KB page if `ET==2`)**: `pa = ((ptd & ~3) << 4) + ((VA[23:18]) << 2)`.
- **L3 (Page, 4 KB page if `ET==2`)**: `pa = ((ptd & ~3) << 4) + ((VA[17:12]) << 2)` (`ET == 1` at L3 is Translation fault `L=3, FT=4`).
- **Access permission check** (`AT = {(is_write), (is_exec), is_super}` vs `ACC = pte[4:2]`, Table H-6 / QEMU `access_table[8][8]`):
  - Returns `FT = 0` (OK), `FT = 2` (Protection violation), or `FT = 3` (Privilege violation).
- **Physical address**:
  - L1 PTE: `{pte[27:20], VA[23:0]}` (16 MB page)
  - L2 PTE: `{pte[27:14], VA[17:0]}` (256 KB page)
  - L3 PTE: `{pte[27:8], VA[11:0]}` (4 KB page)
- **`R` / `M` update**: if `!pte[5]` (`R`) or `(is_write && !pte[6])` (`M`), writes back updated PTE with `R=1` (and `M=1` if write) via `ASI_M_BYPASS`.
- **`SFSR` format on fault**: `new_sfsr = (L << 8) | (AT << 5) | (FT << 2) | 2 | (old_sfsr != 0 ? 1 : 0)` (masked by `0x0001_6FFF`). `SFAR = VA`.
- **`MCR.NF` No-Fault mode**: when `MCR.NF == 1` and fault occurs on a **data** access (not instruction fetch), `SFSR`/`SFAR` are updated, no trap is taken, loads return `0`, and stores are dropped.
- Otherwise faults trap `TT_INST_ACCESS_EX` (`8'h01`) for fetch or `TT_DATA_ACCESS_EX` (`8'h09`) for data.

## 5. Assumption Ledger

- **ASSUMPTION-01 (`error_mode`)**: Synchronous trap while `ET == 0` enters sticky `error_mode` until reset.
- **ASSUMPTION-02 (Bus model)**: Multi-cycle synchronous `bus_req`/`bus_ready` transaction bus rather than 5-stage pipeline hazard/interlock timing.
- **ASSUMPTION-03 (Doubleword/Atomic bus split)**: `LDD`/`STD` issue two 32-bit transfers; `SWAP`/`LDSTUB` translate with `is_write = 1` first, then assert `bus_lock` across the read and write cycles.
- **ASSUMPTION-04 (`WRPSR` invalid CWP)**: `WRPSR` with `new_CWP >= NWINDOWS` raises `TT_ILLEGAL_INST` (`8'h02`).
- **ASSUMPTION-05 (`Ticc` trap number)**: `trap_num = (rs1 + (i ? imm7 : rs2)) & 7'h7F`.
- **ASSUMPTION-06 (No hardware TLB / cache arrays)**: Every `MCR.ME == 1` access performs the hardware page-table walk directly; `ASI 0x03` store flush and `ASI 0x36`/`0x37` cache flash-clear complete as privileged no-ops.
- **ASSUMPTION-07 (32-bit physical address truncation)**: The bus is 32 bits wide (`bus_addr[31:0]`); upper bits `[35:32]` of SRMMU PTD/PTE physical page numbers are ignored in this 32-bit address space model. Also note `MCR.BM` (boot mode) is stored in `MCR[14]` but instruction fetches start at physical `0x0000_0000` with `MCR.ME == 0` at reset.
