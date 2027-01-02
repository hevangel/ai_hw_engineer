# Specification — SuperSPARC (TI TMS390Z50 / Viking)

- **Family**: `design/sun_sparc/` ([#642](https://github.com/hevangel/ai_hw_engineer/issues/642))
- **Member**: `design/sun_sparc/tms390z50/` ([#654](https://github.com/hevangel/ai_hw_engineer/issues/654))
- **Target revision**: SuperSPARC 3.x (`STP1020PGA`, SM50/SM51/SM60) — M1 architectural RTL model

## 1. Architectural Identity & Parameters

| Parameter | Default | Meaning |
| --- | --- | --- |
| `NWINDOWS` | `8` | 8 globals + 8×16 windowed = **136** 32-bit registers; 8-bit `WIM[7:0]`; wrap `7 ↔ 0` |
| `PSR_VER` | `4'h0` | `PSR.impl = 4'h4` (TI), `PSR.ver = 4'h0` (3.x; `4'h1` for 2.x SM40, `4'h4` for SM61) |
| `MBUS_MODE` | `1'b1` | Reset value of `MCR.MBM` (bit 11): `1` = direct MBus (no MXCC), `0` = VBus + MXCC |
| `BOOT_MODE_RESET` | `1'b0` | Reset value of `MCR.BM` (bit 13): `0` boots at PA `0x0_0000_0000`; `1` boots at `0xF_F000_0000` |

`MCR[31:24]` is fixed read-only to `8'h01` (`mmu_impl = 4'h0`, `mmu_ver = 4'h1`, SuperSPARC 3.x). Default reset value of `MCR` is `32'h0100_0800`.

## 2. Integer Unit (SPARC V8)

- Registers: 136×32-bit windowed RF (`%g0` hardwired to `0`), `PSR`, `WIM[7:0]`, `TBR`, `Y`, `PC`, `nPC`, sticky `error_mode`.
- ALU: `ADD`/`SUB`/`ADDX`/`SUBX`/`AND`/`ANDN`/`OR`/`ORN`/`XOR`/`XNOR` (+ `*cc`), `TADDcc`/`TSUBcc`/`TADDccTV`/`TSUBccTV`, `MULSCC`, `SLL`/`SRL`/`SRA`.
- Hardware Multiply/Divide (iterative, synthesizable):
  - `UMUL`/`SMUL`/`UMULcc`/`SMULcc`: 32 cycles, writes 64-bit `{Y, rd}`, updates `icc = {N, Z, 0, 0}` on `*cc`.
  - `UDIV`/`SDIV`/`UDIVcc`/`SDIVcc`: 64-cycle 64÷32 restoring divide, preserves `Y`, raises `TT_DIV_ZERO` (`8'h2A`) on divisor `0`, saturates to `0xFFFFFFFF` (`UDIV`), `0x7FFFFFFF` / `0x80000000` (`SDIV`) with `V=1` on `*cc`; exact `-2^31 / 1` yields `0x80000000` with `V=0`.
- Control/Memory/System: `CALL`, `JMPL`, `Bicc` (with annul), `SETHI`, `SAVE`/`RESTORE`, `RETT`, `Ticc`, `RDY`/`RDASR`/`STBAR` (`rs1=15`), `WRY`/`WRASR`, `RDPSR`/`WRPSR`, `RDWIM`/`WRWIM`, `RDTBR`/`WRTBR`, `FLUSH`, `LD`/`LDUB`/`LDUH`/`LDSB`/`LDSH`/`LDD`, `ST`/`STB`/`STH`/`STD`, `*A` alternate-space variants, `SWAP`/`SWAPA`, `LDSTUB`/`LDSTUBA`.
- Traps: `TT_INST_ACCESS_EX` (`0x01`), `TT_ILLEGAL_INST` (`0x02`), `TT_PRIV_INST` (`0x03`), `TT_FP_DISABLED` (`0x04`), `TT_WIN_OVERFLOW` (`0x05`), `TT_WIN_UNDERFLOW` (`0x06`), `TT_MEM_ALIGN` (`0x07`), `TT_DATA_ACCESS_EX` (`0x09`), `TT_TAG_OVERFLOW` (`0x0A`), `TT_CP_DISABLED` (`0x24`), `TT_DIV_ZERO` (`0x2A`), `Ticc` (`0x80 + n`), external IRQ (`0x11`–`0x1F`).
- External interface: synchronous big-endian **36-bit** transaction bus (`bus_req`, `bus_we`, `bus_lock`, `bus_asi[7:0]`, `bus_addr[35:0]`, `bus_wdata[31:0]`, `bus_be[3:0]`, `bus_ready`, `bus_rdata[31:0]`, `bus_err`), `irl[3:0]`, `error_mode`, retire trace outputs.

## 3. Viking SRMMU (36-bit PA, 65,536 contexts)

### 3.1 `MCR` (`ASI 0x04`, offset `0x000`)

| Bits | Field | Notes |
| --- | --- | --- |
| `31:24` | `IMPL:VER` | Read-only `8'h01` |
| `18` | `DP` | Data prefetcher enable (stored) |
| `16` | `TC` | Tablewalk cacheable in MXCC (stored) |
| `15` | `AC` | Alternate cacheable (stored) |
| `14` | `SP` | Bus snoop enable (stored) |
| `13` | `BM` | Boot mode: when `ME == 0`, I-fetches use PA `{8'hFF, pc[27:0]}` |
| `12` | `PC` | Parity check enable (stored) |
| `11` | `MBM` | MBus mode (`1` = direct MBus / no MXCC, `0` = VBus + MXCC) |
| `10` | `SB` | Store buffer enable (stored) |
| `9` | `IC` | I-cache enable (stored) |
| `8` | `DC` | D-cache enable (stored) |
| `7` | `PSO` | Partial store order (stored) |
| `1` | `NF` | No-fault mode (suppresses data access trap, updates `SFSR`/`SFAR`, returns `0` on read) |
| `0` | `ME` | MMU enable |

Writes to offset `0x000` preserve `MCR[31:24]` and update `mcr_lo <= wdata[23:0]`.

### 3.2 MMU Registers (`ASI 0x04`, supervisor only)

| Offset | Register | Mask | Behavior |
| --- | --- | --- | --- |
| `0x000` | `MCR` | `0x00FFFFFF` (RO `31:24 = 0x01`) | RW |
| `0x100` | `CTPR` | `0xFFFFFFC0` | RW |
| `0x200` | `CTXR` | `0x0000FFFF` | RW (65,536 contexts) |
| `0x300` | `SFSR` | `0xFFFFFFFF` | RO, **clear-on-read**; writes ignored |
| `0x400` | `SFAR` | `0xFFFFFFFF` | RO; writes ignored |
| `0x1000` | `TRCR` | `0xFFFFFFFF` | RW |
| `0x1300` | `SFSR` (diag) | `0xFFFFFFFF` | RW (no clear-on-read) |
| `0x1400` | `SFAR` (diag) | `0xFFFFFFFF` | RW |

### 3.3 Address Translation & Boot Mode

- `MCR.ME == 0`:
  - Instruction fetch: `MCR.BM ? {8'hFF, pc[27:0]} : {4'h0, pc}`.
  - Data access: `{4'h0, ea}` (`MCR.BM` does not affect data accesses).
- `ASI 0x20`–`0x2F` (`asi[7:4] == 4'h2`, supervisor only): physical bypass `pa = {asi[3:0], ea}` (full 36-bit / 64 GiB).
- `MCR.ME == 1`, `ASI 0x08`–`0x0B`: 3-level big-endian walk:
  - L0: `{ctpr, 4'b0} + {18'd0, ctxr[15:0], 2'b0}`
  - L1: `{ptd[31:2], 6'd0} + {26'd0, va[31:24], 2'b0}` (`ET=2` -> 16 MB page `{pte[31:20], va[23:0]}`)
  - L2: `{ptd[31:2], 6'd0} + {28'd0, va[23:18], 2'b0}` (`ET=2` -> 256 KB page `{pte[31:14], va[17:0]}`)
  - L3: `{ptd[31:2], 6'd0} + {28'd0, va[17:12], 2'b0}` (`ET=2` -> 4 KB page `{pte[31:8], va[11:0]}`)
- Permission checking uses SPARC V8 Appendix H Table H-6 (`srmmu_check_perm`).
- Accessed (`R`, bit 5) and Modified (`M`, bit 6) bits are written back via `S_PTW_UPD` when needed.
- `SFSR` fault format: `{22'd0, lvl[1:0], at[2:0], ft[2:0], 1'b1, (old_sfsr != 0)}`.

### 3.4 Viking-Specific ASIs (supervisor only)

| ASI | Name | Semantics |
| --- | --- | --- |
| `0x03` | `ASI_M_FLUSH_PROBE` | `STA` flush no-op; `LDA` probes 36-bit table walk (`va[11:8]`: 0 page, 1 seg, 2 reg, 3 ctx, 4 entire) |
| `0x36` | `ASI_M_IC_FLCLEAR` | I-cache flash clear / unlock stub (no-op) |
| `0x37` | `ASI_M_DC_FLCLEAR` | D-cache flash clear / unlock stub (no-op) |
| `0x38` | `ASI_M_BPREG` | `ea[9:8]`: `0` `bp_val[35:0]`, `1` `bp_mask[35:0]`, `2` `bp_ctl[6:0]`, `3` `bp_stat[3:0]` (**clear-on-read**). Supports 32-bit `LDA`/`STA` (low 32 bits) and 64-bit big-endian `LDDA`/`STDA` (even `rd` = `{28'd0, reg[35:32]}`, odd `rd|1` = `reg[31:0]`). |
| `0x39` | `ASI_M_DCDR` | `LDA` returns `32'd0`; `STA` ignored |
| `0x49` | `ASI_M_BPCTRV` | `bp_ctrv[31:0]` RW |
| `0x4A` | `ASI_M_BPCTRC` | `bp_ctrc[1:0]` RW |
| `0x4B` | `ASI_M_BPCTRS` | `bp_ctrs[1:0]` RW |
| `0x4C` | `ASI_M_ACTION` | `bp_action[12:0]` RW (bit 12 = `VIKING_ACTION_MIX = 0x1000`) |

All other unimplemented ASIs raise `TT_DATA_ACCESS_EX` (`8'h09`).

## 4. Assumption Ledger

- **ASSUMPTION-01**: Synchronous trap while `ET == 0` enters sticky `error_mode` until reset.
- **ASSUMPTION-02**: Single-issue multi-cycle synchronous request/ready bus (no 3-wide superscalar grouping, interlock, or store-buffer timing).
- **ASSUMPTION-03**: `LDD`/`STD` issue two 32-bit transfers; `SWAP`/`LDSTUB` translate with `is_write = 1` then hold `bus_lock`.
- **ASSUMPTION-04**: `WRPSR` with new `CWP >= NWINDOWS` raises `TT_ILLEGAL_INST` (`8'h02`).
- **ASSUMPTION-05**: `Ticc` trap number is `(rs1 + (i ? imm7 : rs2)) & 7'h7F`.
- **ASSUMPTION-06**: No hardware TLB, L1 cache arrays, or MXCC L2 controller; `ASI 0x03` store flush and `ASI 0x36`/`0x37` complete as no-ops, `ASI 0x39` reads `0`.
- **ASSUMPTION-07**: `ASI 0x38` 32-bit `LDA`/`STA` accesses bits `[31:0]` of `bp_val`/`bp_mask`; 64-bit `LDDA`/`STDA` accesses full 36-bit values in big-endian register pairs (`even` = high 4 bits zero-extended, `odd` = low 32 bits).
- **ASSUMPTION-08**: `MCR.MBM` defaults to `MBUS_MODE = 1'b1` and `MCR.BM` defaults to `BOOT_MODE_RESET = 1'b0`; both can be modified by `STA` to `ASI 0x04` offset `0x000` (reset values remain parameterizable).
- **ASSUMPTION-09**: Viking breakpoint registers (`ASI 0x38`, `0x49`–`0x4C`) implement architectural storage and clear-on-read `bp_stat` semantics matching QEMU `ldst_helper.c`, without injecting live bus-comparison breakpoint traps.
