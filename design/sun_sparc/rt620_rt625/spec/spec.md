# Specification — Ross hyperSPARC (RT620 / RT625)

- **Family**: `design/sun_sparc/` ([#642](https://github.com/hevangel/ai_hw_engineer/issues/642))
- **Member**: `design/sun_sparc/rt620_rt625/` ([#657](https://github.com/hevangel/ai_hw_engineer/issues/657))
- **Target revision**: Ross `RT620` CPU + `RT625`/`RT626` CMTU — M1 architectural RTL model

## 1. Architectural Identity & Parameters

| Parameter | Default | Meaning |
| --- | --- | --- |
| `NWINDOWS` | `8` | 8 globals + 8×16 windowed = **136** 32-bit registers; 8-bit `WIM[7:0]`; wrap `7 ↔ 0` |
| `PSR_VER` | `4'hF` | `PSR.impl = 4'h1` (Cypress/ROSS), `PSR.ver = 4'hF` (`RT620`; `4'hE` for `RT625`/`RT626` variant) |
| `MBUS_MID` | `4'h0` | Reset value of `MCR.MID[18:15]` (4-bit MBus Module ID) |
| `BOOT_MODE_RESET` | `1'b0` | Reset value of `MCR.BM` (bit 14): `0` boots at PA `0x0_0000_0000`; `1` boots at `0xF_F000_0000` |

`MCR[31:24]` is fixed read-only to `8'h17` (`mmu_impl = 4'h1`, `mmu_ver = 4'h7`, per NetBSD `cpu.c`).

## 2. Integer Unit (SPARC V8 + `%iccr`)

- Registers: 136×32-bit windowed RF (`%g0` hardwired to `0`), `PSR`, `WIM[7:0]`, `TBR`, `Y`, **`%iccr` (`%asr31`)**, `PC`, `nPC`, sticky `error_mode`.
- **`%iccr` (`%asr31`, per Linux `ross.h`)**:
  - `RDASR %asr31, rd` (`rs1 == 5'd31`): returns `{30'd0, iccr_ftd, iccr_ice}`.
  - `WRASR rs1, op2, %asr31` (`rd == 5'd31`): updates `iccr_ftd <= wr_xor_val[1]`, `iccr_ice <= wr_xor_val[0]`.
  - **`FLUSH` trap rule**: when `iccr_ftd == 1'b0`, `FLUSH` raises `TT_UNIMP_FLUSH` (`8'h25`, SPARC V8 Manual Table 7-1). When `iccr_ftd == 1'b1`, `FLUSH` completes as a no-op.
- Hardware Multiply/Divide (iterative, synthesizable): 32-cycle `UMUL`/`SMUL` and 64-cycle 64÷32 restoring `UDIV`/`SDIV` with V8 clamping and `TT_DIV_ZERO` (`8'h2A`).
- External interface: synchronous big-endian **36-bit** transaction bus (`bus_addr[35:0]`), `irl[3:0]`, `error_mode`, retire trace outputs.

## 3. RT625/RT626 CMTU SRMMU (36-bit PA, 65,536 contexts)

### 3.1 `MCR` (`ASI 0x04`, offset `0x000`)

| Bits | Field | Notes |
| --- | --- | --- |
| `31:24` | `IMPL:VER` | Read-only `8'h17` |
| `21` | `CWR` | Cache wrap enable (stored) |
| `20` | `SE` | Coherent bus snoop enable (stored) |
| `19` | `WBE` | Write buffer enable (stored) |
| `18:15` | `MID` | 4-bit MBus Module ID |
| `14` | `BM` | Boot Mode: when `ME == 0`, I-fetches use PA `{8'hFF, pc[27:0]}` |
| `13` | `C` | Cacheable when MMU disabled (stored) |
| `12` | `CS` | L2 cache size: `0` = 128 KB, `1` = 256 KB (stored) |
| `11` | `MR` | Memory reflection (stored) |
| `10` | `CM` | Cache mode: `0` = write-through, `1` = copy-back (stored) |
| `8` | `CE` | Cache enable (stored) |
| `1` | `NF` | No-fault mode (suppresses data trap, updates `SFSR`/`SFAR`, returns `0` on read) |
| `0` | `ME` | MMU enable |

### 3.2 MMU Registers (`ASI 0x04`, supervisor only)

| Offset | Register | Mask | Behavior |
| --- | --- | --- | --- |
| `0x000` | `MCR` | `0x00FFFFFF` (RO `31:24 = 0x17`) | RW |
| `0x100` | `CTPR` | `0xFFFFFFC0` | RW |
| `0x200` | `CTXR` | `0x0000FFFF` | RW (65,536 contexts) |
| `0x300` | `SFSR` | `0xFFFFFFFF` | RO, **clear-on-read** |
| `0x400` | `SFAR` | `0xFFFFFFFF` | RO |
| `0x500` | `AFSR` | `0xFFFFFFFF` | RO, **clear-on-read** (`AFO[0]`, `AFA[7:4]`, `BE[10]`, `TO[11]`, `UC[12]`, `SE[13]`) |
| `0x600` | `AFAR` | `0xFFFFFFFF` | RO |
| `0x1000` | `TRCR` | `0xFFFFFFFF` | RW |
| `0x1300` | `SFSR` (diag) | `0xFFFFFFFF` | RW (no clear-on-read) |
| `0x1400` | `SFAR` (diag) | `0xFFFFFFFF` | RW |
| `0x1500` | `AFSR` (diag) | `0xFFFFFFFF` | RW |
| `0x1600` | `AFAR` (diag) | `0xFFFFFFFF` | RW |

### 3.3 Address Translation & hyperSPARC ASIs

- `MCR.ME == 0`: I-fetch uses `MCR.BM ? {8'hFF, pc[27:0]} : {4'h0, pc}`; data uses `{4'h0, ea}`.
- `ASI 0x20`–`0x2F` (`asi[7:4] == 4'h2`, supervisor only): physical bypass `{asi[3:0], ea}`.
- `MCR.ME == 1`, `ASI 0x08`–`0x0B`: 36-bit 3-level walk (16 MB / 256 KB / 4 KB), Table H-6 permissions, `R`/`M` writeback, `SFSR`/`SFAR`, `MCR.NF`.
- `ASI 0x03` (`ASI_M_FLUSH_PROBE`): `STA` flush no-op; `LDA` probes 36-bit walk.
- `ASI 0x31` (`ASI_HICACHECLR` / `ASI_M_FLUSH_IWHOLE`): hyperSPARC whole I-cache flash clear (`STA` no-op, supervisor only).
- All other unimplemented ASIs raise `TT_DATA_ACCESS_EX` (`8'h09`).

## 4. Assumption Ledger

- **ASSUMPTION-01**: Synchronous trap while `ET == 0` enters sticky `error_mode` until reset.
- **ASSUMPTION-02**: Single-issue multi-cycle synchronous request/ready bus (no 2-way superscalar issue or 18/37-cycle hardware mul/div latency claim).
- **ASSUMPTION-03**: `LDD`/`STD` issue two 32-bit transfers; `SWAP`/`LDSTUB` translate with `is_write = 1` then hold `bus_lock`.
- **ASSUMPTION-04**: `WRPSR` with new `CWP >= NWINDOWS` raises `TT_ILLEGAL_INST` (`8'h02`).
- **ASSUMPTION-05**: `Ticc` trap number is `(rs1 + (i ? imm7 : rs2)) & 7'h7F`.
- **ASSUMPTION-06**: No hardware TLB, 8 KB I-cache, or external RT627/RT628 L2 arrays; `ASI 0x03` flush and `ASI 0x31` complete as no-ops.
- **ASSUMPTION-07**: `%iccr` (`%asr31`) resets to `2'b00` (`FTD = 0`, `ICE = 0`); software sets `FTD = 1` to disable `TT_UNIMP_FLUSH` (`8'h25`), matching Linux `ross.h` and NetBSD `cpumatch_hypersparc`.
- **ASSUMPTION-08**: `MCR.MID` defaults to `4'h0` and `MCR.BM` defaults to `1'b0`; both are parameterizable and writable via `ASI 0x04`.
- **ASSUMPTION-09**: `AFSR`/`AFAR` implement architectural storage, clear-on-read at `0x500`, and diagnostic RW at `0x1500`/`0x1600`, without asynchronous MBus write-error trap injection.
