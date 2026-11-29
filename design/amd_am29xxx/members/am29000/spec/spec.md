# Specification: AMD Am29000 — Streamlined Instruction Processor

**Status: derived.** Complete architectural, pin, bus-channel, MMU,
BTC, exception, and instruction-set contract derived from the primary
AMD sources.

Primary sources:
- Am29000 Data Sheet, Publication # 09075 Rev. C Amendment 0
  (November 1989), in the 1990 *29K Family Data Book*, pages 1-3..1-111
  (contract of record for pins, opcodes, traps, channel protocol, reset).
- *Am29000 Streamlined Instruction Processor User's Manual* (© 1987
  Advanced Micro Devices) (detailed instruction semantics, ALU carry/
  overflow/step definitions, BTC organization, pipeline behavior).
- Provenance and SHA256 hashes: `references/README.md`.

## 1. Device identity

- Full 32-bit, three-bus RISC processor, CMOS, 23 MIPS sustained at
  33 MHz; 33/25/20/16 MHz speed grades (1990 Data Book p. 1-3).
- First documented: **1987\*** (© 1987 *Am29000 User's Manual* front
  matter; the datasheet chapter in the 1990 *29K Family Data Book* is
  Publication # 09075 Rev. C Amendment 0, November 1989).
- Packages: 169-lead PGA (141 signal pins, 27 VCC/GND, 1 alignment
  pin D-4 `PIN169`), 164-lead CQFP (141 signal pins, no `PIN169`) (pp.
  1-7, 1-10, 1-20).

## 2. Architected resources (pp. 1-3, 1-21..1-35)

- **192 general-purpose registers (GPRs)**: 64 global (`gr1` Stack
  Pointer, `gr64..gr127`), 128 local (`lr0..lr127`), plus `gr0`
  indirect-pointer selector; `gr2..gr63` unimplemented.
- **Special-purpose registers (SPRs)**: 15 protected registers (`0..14`)
  and 12 unprotected registers (`128..135`, `160..162`, `164`).
- **64-entry TLB MMU**: 2-way set-associative x 32 lines (128 32-bit
  TLB registers `0..127`), 1/2/4/8 KB pages, 8-bit PID/TID, 6 protection
  bits (`SR/SW/SE/UR/UW/UE`), `IO` redirect, `PGM[1:0]`, `Usage`.
- **512-byte Branch Target Cache (BTC)**: 2-way set-associative x 16
  lines x 4 instructions (128 words), 26-bit address tag `[31:6]` +
  2-bit Space ID (`{SM, RE}`) + 4 Valid bits per block.
- **Four-stage pipeline**: Fetch, Decode, Execute, Write-Back with
  internal operand forwarding, 1-instruction branch delay slot, and
  Pipeline Hold mode.

## 3. External interface (141 signal pins; pp. 1-10, 1-17..1-20)

All outputs except `MSERR` may be three-stated by active-low `TEST_n`.
All three-state and bidirectional outputs except `SYSCLK` are disabled
while the processor grants the channel (`BGRT_n` active) (p. 1-17).
Active-low datasheet signals are denoted with `_n` in RTL.

### 3.1 Signal inventory

| Group | Pins | Dir / Type | Function & Polarity |
|---|---|---|---|
| Address bus | `A[31:0]` | out, 3-state, sync | Byte address (first word address in burst) |
| Data bus | `D[31:0]` | bidir, sync | Load/store data bus |
| Instruction bus | `I[31:0]` | in, sync | Instruction fetch bus |
| Clocks | `INCLK`, `SYSCLK` | in / bidir | `SYSCLK = INCLK / 2` when `PWRCLK=VDD`; else `SYSCLK` input |
| Reset / Test | `RESET_n`, `TEST_n` | in, async | Active-low Reset and Test (3-state all except `MSERR_n`) |
| CPU Control | `CNTL[1:0]` | in, async | `00` Load Test Instruction, `01` Step, `10` Halt, `11` Normal |
| Data channel req | `DREQ_n`, `DREQT[1:0]`, `OPT[2:0]`, `PDA_n`, `RW_n` | out, 3-state, sync | Active-low request/pipelined; `RW_n=1` read, `0` write |
| Data channel resp | `DRDY_n`, `DERR_n`, `CDA_n`, `PEN_n` | in, sync | Active-low ready/error/coproc accept/pipeline enable |
| Data burst | `DBREQ_n`, `DBACK_n` | out 3-state / in, sync | Active-low burst request / acknowledge |
| Inst channel req | `IREQ_n`, `IREQT`, `PIA_n` | out, 3-state, sync | Active-low inst request/pipelined; `IREQT` space (`0` mem, `1` ROM) |
| Inst channel resp | `IRDY_n`, `IERR_n`, `IBREQ_n`, `IBACK_n` | in / out 3-state / in, sync | Active-low inst ready, error, burst req/ack |
| Arbitration / Lock | `BREQ_n`, `BGRT_n`, `BINV_n`, `LOCK_n` | in / out / out / out 3-state, sync | Active-low bus req, grant, bus invalid, interlock |
| MMU / Status | `MPGM[1:0]`, `SUP_US_n`, `STAT[2:0]` | out (3-state except STAT), sync | TLB `PGM[1:0]`, Supervisor(`1`)/User(`0`), previous-cycle status |
| Interrupts / Traps | `INTR_n[3:0]`, `TRAP_n[1:0]`, `WARN_n` | in, async (`WARN_n` falling-edge) | Active-low; `INTR_n[0]` highest priority (`INTR_n[3]` lowest); `TRAP_n[0]` highest |
| Master / Slave | `MSERR_n` | out, sync (never 3-stated) | Active-low output driver mismatch indicator |
| Non-signal pins | `PWRCLK`, `PIN169` (D-4), 27 `VCC/GND` | power / align | `PWRCLK` clock-driver supply; `PIN169` PGA alignment |

### 3.2 Pin encoding tables (pp. 1-17..1-19)

**`CNTL[1:0]` (p. 1-17):**
- `2'b00`: Load Test Instruction Mode (loads instruction from `I[31:0]` directly; cancels active `IREQ_n` via `BINV_n`)
- `2'b01`: Step Mode (single-instruction step)
- `2'b10`: Halt Mode (suspends execution; enters from Reset without protection violation)
- `2'b11`: Normal Executing Mode

**`DREQT[1:0]` (valid when `DREQ_n == 0`, p. 1-17):**
- `2'b00`: Instruction/data memory access (including interrupt/trap vector fetches)
- `2'b01`: Input/output access
- `2'b1x`: Coprocessor transfer

**`IREQT` (valid when `IREQ_n == 0`, p. 1-18):**
- `1'b0`: Instruction/data memory access
- `1'b1`: Instruction read-only memory (ROM) access

**`OPT[2:0]` (reflects `inst[18:16]` when `DREQ_n == 0`, p. 1-19; `000` for vector fetch):**
- `DREQT[1]=0, DREQT[0]=x, OPT=3'b000`: Word-length access (32-bit)
- `DREQT[1]=0, DREQT[0]=x, OPT=3'b001`: Byte access (8-bit)
- `DREQT[1]=0, DREQT[0]=x, OPT=3'b010`: Half-word access (16-bit)
- `DREQT[1]=0, DREQT[0]=0, OPT=3'b100`: Instruction ROM access (as data)
- `DREQT[1]=0, DREQT[0]=0, OPT=3'b101`: Cache control
- `DREQT[1]=0, DREQT[0]=0, OPT=3'b110`: ADAPT29K accesses
- All others: Reserved (`OPT[2:0]` is user-defined for coprocessor transfers when `DREQT[1]==1`)

**`STAT[2:0]` (execution stage state on previous cycle, p. 1-19):**
- `3'b000`: Halt or Step Modes
- `3'b001`: Pipeline Hold Mode
- `3'b010`: Load Test Instruction Mode / Halt/Freeze
- `3'b011`: Wait Mode
- `3'b100`: Interrupt Return (`IRET` / `IRETINV`)
- `3'b101`: Taking Interrupt or Trap
- `3'b110`: Non-sequential Instruction Fetch
- `3'b111`: Executing Mode

### 3.3 Channel protocols (pp. 1-89..1-99)

1. **Simple access**: `IREQ_n`/`DREQ_n` asserted with `A[31:0]` and controls held until `IRDY_n`/`DRDY_n` (or `CDA_n` for coprocessor store, or `IERR_n`/`DERR_n`).
2. **Pipelined access**: Sampled `PEN_n == 0` during a primary access latches address/controls in the slave, allowing a second access of the same type (`PIA_n == 0` or `PDA_n == 0`, with `IREQ_n`/`DREQ_n == 1`) while the primary completes. One pipelined access max per channel; processor does not issue a pipelined store while a load is primary. Cancelled if trap/interrupt occurs before becoming primary.
3. **Burst-mode access**: Requested via `IBREQ_n == 0` (instruction prefetches except at `addr[9:2] == 8'hFF` 1-KB boundary) or `DBREQ_n == 0` (`LOADM`/`STOREM` with count > 0). Established when `IBACK_n == 0` / `DBACK_n == 0` while address is on `A[31:0]`. Next cycle removes `IREQ_n`/`DREQ_n` while keeping `IBREQ_n`/`DBREQ_n` asserted.
   - Preempted by processor on 1-KB boundary (`addr[9:2] == 8'hFF` crossing), `BREQ_n` arbitration, or final word of `LOADM`/`STOREM` (last transfer runs as simple access).
   - Suspended (instruction only) by deasserting `IBREQ_n` when IPB is full; when reactivated, `IRDY_n` cannot complete in the reactivation cycle (1-cycle delay rule, p. 1-96).
   - Preempted by slave by deasserting `IBACK_n`/`DBACK_n`.
4. **Access cancellation (`BINV_n`)**: Asserted concurrently with `IREQ_n`/`DREQ_n` to cancel instruction/data accesses on trap/interrupt, TLB miss/protection violation, `LOADSET` store protection fault, partial BTC fetch-ahead cancel, or Test Instruction entry.
5. **Arbitration (`BREQ_n`/`BGRT_n`)**: Processor completes pending primary access, preempts bursts, asserts `BGRT_n == 0` and single-cycle `BINV_n == 0`, three-states channel outputs. Held off while `LOCK_n == 0`. On `BREQ_n` deassertion, processor asserts `BINV_n == 0` for one cycle and deasserts `BGRT_n`.
6. **Reset (`RESET_n`)**: Sampled/entered within 4 cycles; `RESET_n` must be low >= 4 cycles. Sets `CPS = 32'h0000_0173`, `CFG.CD = 1`, `CFG.DW = 0`, `CHC.CV = 0`. Exits 3-4 cycles after `RESET_n` rises, initiating instruction fetch from Instruction ROM (`IREQT = 1`) address `32'h0000_0000`.

## 4. Programming model (pp. 1-36..1-56)

### 4.1 General-Purpose Registers
- `gr0`: Indirect pointer selector (`IPA` for `RA==0`, `IPB` for `RB==0`, `IPC` for `RC==0`).
- `gr1`: Stack Pointer (32-bit virtual address).
- `gr2..gr63`: Unimplemented (Banks 0..3).
- `gr64..gr127`: 64 Global registers (Banks 4..7).
- `lr0..lr127` (`inst_reg[7]==1`): 128 Local registers (Banks 8..15), addressed as `abs_reg = 128 + ((gr1[8:2] + reg[6:0]) & 7'h7F)`.
- Protection (`RBP[15:0]`): In User mode (`CPS.SM == 0`), accessing (read or write) an absolute register in bank `abs_reg[7:4]` with `RBP[bank] == 1` triggers Protection Violation trap (vector 5).

### 4.2 Special-Purpose Registers (pp. 1-41..1-53)

**Protected SPRs (`0..14`; User-mode read/write triggers Trap 5):**
- `0` `VAB`: `[31:16]` Vector Area Base Address, `[15:0]=0`.
- `1` `OPS`: Old Processor Status (copy of `CPS` on trap; copied back to `CPS` on `IRET`/`IRETINV`).
- `2` `CPS`: Current Processor Status (reset `32'h0000_0173`):
  - `[15] CA` Coprocessor Active, `[14] IP` Interrupt Pending, `[13] TE` Trace Enable, `[12] TP` Trace Pending, `[11] TU` Trap Unaligned, `[10] FZ` Freeze, `[9] LK` Lock, `[8] RE` ROM Enable, `[7] WM` Wait Mode, `[6] PD` Physical Data, `[5] PI` Physical Inst, `[4] SM` Supervisor Mode, `[3:2] IM` Interrupt Mask (`00` INTR0, `01` INTR1-0, `10` INTR2-0, `11` INTR3-0), `[1] DI` Disable External Interrupts, `[0] DA` Disable All Interrupts & Maskable Traps.
- `3` `CFG`: Configuration: `[31:24] PRL` (RO `8'h00`), `[5] DW` Data Width Enable (reset `0`), `[4] VF` Vector Fetch (`1`=vector table, `0`=64-inst blocks), `[3] RV` ROM Vector Area, `[2] BO` Byte Order (`0`=big-endian, `1`=little-endian), `[1] CP` Coprocessor Present, `[0] CD` Cache Disable (reset `1`, delayed until next non-seq fetch).
- `4` `CHA`: Channel Address (frozen when `CPS.FZ==1`).
- `5` `CHD`: Channel Data (frozen when `CPS.FZ==1`).
- `6` `CHC`: Channel Control: `[31:24] CNTL` (`inst[23:16]`), `[23:16] CR` Count Remaining, `[15] LS` (`1`=load, `0`=store), `[14] ML` Multiple, `[13] ST` LOADSET, `[12] LA` Lock Active, `[10] TF` Transaction Faulted, `[9:2] TR` Target Register (abs), `[1] NN` Not Needed, `[0] CV` Contents Valid (reset `0`).
- `7` `RBP`: `[15:0]` Bank 15..0 Protection Bits.
- `8` `TMC`: `[23:0]` Timer Counter (decrements every cycle; reloads from `TMR[23:0]` on `0`).
- `9` `TMR`: `[26] OV` Overflow, `[25] IN` Interrupt, `[24] IE` Interrupt Enable, `[23:0]` Timer Reload Value.
- `10` `PC0`: `[31:2]` Decode-stage PC (frozen when `FZ==1`).
- `11` `PC1`: `[31:2]` Execute-stage PC (frozen when `FZ==1`).
- `12` `PC2`: `[31:2]` Write-back-stage PC (frozen when `FZ==1`).
- `13` `MMUC`: `[9:8] PS` Page Size (`00`=1K, `01`=2K, `10`=4K, `11`=8K; 1-cycle delay), `[7:0] PID`.
- `14` `LRU`: `[6:1]` Recommended replacement TLB entry, `[0]=0`.

**Unprotected SPRs:**
- `128` `IPC`, `129` `IPA`, `130` `IPB`: `[9:2]` 8-bit absolute register indirect pointers (`[1:0]=0`).
- `131` `Q`: `[31:0]` Quotient / Multiplier / Remainder.
- `132` `SR` (ALU Status): `[11] DF` Divide Flag (frozen when `FZ==1`), `[10] V` Overflow, `[9] N` Negative, `[8] Z` Zero, `[7] C` Carry (frozen when `FZ==1`), `[6:5] BP` Byte Pointer (frozen when `FZ==1`), `[4:0] FC` Funnel Shift Count.
- `133` `BPR`: `[1:0]` alias to `SR[6:5]` (`BP`).
- `134` `FCR`: `[4:0]` alias to `SR[4:0]` (`FC`).
- `135` `MC`: `[7:0]` alias to `CHC[23:16]` (`CR`).
- `160` `FPE`: `[8] FF`, `[7:6] FRM`, `[5] DM`, `[4] XM`, `[3] UM`, `[2] VM`, `[1] RM`, `[0] NM`.
- `161` `INTE`: `[1] DO`, `[0] MO`.
- `162` `FPS`: `[13:8]` trap bits (`DT,XT,UT,VT,RT,NT`), `[5:0]` sticky bits (`DS,XS,US,VS,RS,NS`).
- `164` `EXOP`: `[7:0] IOP` trapping instruction opcode.

### 4.3 TLB Registers (`0..127`, pp. 1-54..1-56)
- Supervisor-only via `MFTLB` (`0xB6`) / `MTTLB` (`0xBE`); User-mode access triggers Trap 5.
- Word 0 (even `reg[0]==0`): `[31:15] VTAG`, `[14] VE`, `[13] SR`, `[12] SW`, `[11] SE`, `[10] UR`, `[9] UW`, `[8] UE`, `[7:0] TID`.
- Word 1 (odd `reg[0]==1`): `[31:10] RPN`, `[7:6] PGM[1:0]`, `[1] U` Usage (shared per line), `[0] IO`.

## 5. Instruction set (1990 Data Book Rev. C, pp. 1-57..1-63, 1-77; UM Ch. 8)

All 32-bit fixed-width instructions: `op = inst[31:24]`, `RC/VN/CNTL = inst[23:16]`, `RA = inst[15:8]`, `RB/I = inst[7:0]`. For `M`-bit opcodes (`op[0]`), `M=0` uses `REG[RB]`, `M=1` uses zero-extended `I`. For branches (`A = op[0]`), `A=0` is PC-relative `PC1 + (sext(imm16) << 2)`, `A=1` is absolute `zext(imm16) << 2` where `imm16 = {inst[23:16], inst[7:0]}`.
Boolean `TRUE` = `32'h8000_0000` (MSB=1), `FALSE` = `32'h0000_0000` (MSB=0).

- **Constants**: `0x01 CONSTN` (`32'hFFFF_0000 | imm16`), `0x02 CONSTH` (`{imm16, RA[15:0]}`), `0x03 CONST` (`{16'h0, imm16}`).
- **Integer Arithmetic** (all update `SR.{V,N,Z,C}`, except `C` frozen if `FZ==1`):
  - `0x14/15 ADD`, `0x10/11 ADDS`, `0x12/13 ADDU`, `0x1C/1D ADDC`, `0x18/19 ADDCS`, `0x1A/1B ADDCU`
  - `0x24/25 SUB` (`SRCA + ~SRCB + 1`), `0x20/21 SUBS`, `0x22/23 SUBU`, `0x2C/2D SUBC`, `0x28/29 SUBCS`, `0x2A/2B SUBCU`
  - `0x34/35 SUBR` (`~SRCA + SRCB + 1`), `0x30/31 SUBRS`, `0x32/33 SUBRU`, `0x3C/3D SUBRC`, `0x38/39 SUBRCS`, `0x3A/3B SUBRCU`
  - Unsigned overflow/underflow traps (Trap 2 Out of Range): `ADDU/ADDCU` on `carry_out==1`; `SUBU/SUBCU/SUBRU/SUBRCU` on `carry_out==0` (borrow). Signed traps on `V==1`. `DEST` is written even when trapping.
  - Multiply/Divide steps: `0x64/65 MUL`, `0x66/67 MULL`, `0x74/75 MULU`, `0x68/69 DIV0`, `0x6A/6B DIV`, `0x6C/6D DIVL`, `0x6E/6F DIVREM` (exact UM 8-57..8-102).
- **Compare & Assert**:
  - `0x40/41 CPLT`, `0x42/43 CPLTU`, `0x44/45 CPLE`, `0x46/47 CPLEU`, `0x48/49 CPGT`, `0x4A/4B CPGTU`, `0x4C/4D CPGE`, `0x4E/4F CPGEU`, `0x60/61 CPEQ`, `0x62/63 CPNEQ`, `0x2E/2F CPBYTE`.
  - `0x50..5F` `ASLT..ASGEU`, `0x70/71 ASEQ`, `0x72/73 ASNEQ` (if condition false, trap to `VN = inst[23:16]`; User mode `VN < 64` -> Trap 5).
- **Logical** (update `SR.{N,Z}`; `C/V` cleared or unchanged per ALU): `0x90/91 AND`, `0x92/93 OR`, `0x94/95 XOR`, `0x96/97 XNOR`, `0x98/99 NOR`, `0x9A/9B NAND`, `0x9C/9D ANDN`.
- **Shift & Byte/Half-Word**: `0x80/81 SLL`, `0x82/83 SRL`, `0x86/87 SRA`, `0x7A/7B EXTRACT`, `0x0A/0B EXBYTE`, `0x0C/0D INBYTE`, `0x7C/7D EXHW`, `0x7E EXHWS`, `0x78/79 INHW`.
- **Data Movement**: `0x16/17 LOAD`, `0x06/07 LOADL`, `0x26/27 LOADSET`, `0x36/37 LOADM`, `0x1E/1F STORE`, `0x0E/0F STOREL`, `0x3E/3F STOREM`, `0xC6 MFSR`, `0xCE MTSR`, `0x04 MTSRIM`, `0xB6 MFTLB`, `0xBE MTTLB`.
- **Branch** (all execute 1 delay-slot instruction; `CALL/CALLI` save `PC1 + 8` = `delay_pc + 4`): `0xA0/A1 JMP`, `0xA4/A5 JMPF`, `0xA8/A9 CALL`, `0xAC/AD JMPT`, `0xB4/B5 JMPFDEC`, `0xC0 JMPI`, `0xC4 JMPFI`, `0xC8 CALLI`, `0xCC JMPTI`.
- **Miscellaneous**: `0x08/09 CLZ`, `0x9E SETIP`, `0x9F INV`, `0x88 IRET`, `0x8C IRETINV`, `0x89 HALT` (User-mode `HALT`/`IRET`/`IRETINV` -> Trap 5, except `HALT` right after reset if entered via `CNTL=10`).
- **Trapping Arithmetic & Reserved Emulation Opcodes (1990 Data Book Figure 54, p. 1-77)**:
  - `0xD7 EMULATE` -> loads `IPA/IPB`, traps to `VN = inst[23:16]` (User `VN < 64` -> Trap 5).
  - `0xD8..DD` -> reserved traps `24..29`.
  - `0xDE MULTM` (30), `0xDF MULTMU` (31), `0xE0 MULTIPLY` (32), `0xE1 DIVIDE` (33), `0xE2 MULTIPLU` (34), `0xE3 DIVIDU` (35), `0xE4 CONVERT` (36), `0xE5 SQRT` (37), `0xE6 CLASS` (38).
  - `0xE7..E9` -> reserved traps `39..41`.
  - `0xEA FEQ` (42), `0xEB DEQ` (43), `0xEC FGT` (44), `0xED DGT` (45), `0xEE FGE` (46), `0xEF DGE` (47), `0xF0 FADD` (48), `0xF1 DADD` (49), `0xF2 FSUB` (50), `0xF3 DSUB` (51), `0xF4 FMUL` (52), `0xF5 DMUL` (53), `0xF6 FDIV` (54), `0xF7 DDIV` (55), `0xF8` reserved (56), `0xF9 FDMUL` (57), `0xFA..FF` reserved (`58..63`).
  - All other unencoded opcodes -> Illegal Opcode trap (vector 0).

## 6. Data formats and external accesses (pp. 1-64..1-74)

- `BO=0` big-endian: byte `0` at `[31:24]`, byte `3` at `[7:0]`. `BO=1` little-endian: byte `0` at `[7:0]`, byte `3` at `[31:24]`.
- `CPS.TU=1` on `CE=0, AS=0`: `OPT=000` with `addr[1:0]!=0` or `OPT=010` with `addr[0]!=0` causes Unaligned Access trap (vector 1).
- `CFG.DW=0`: full-word external load/store; `SB=1` writes `addr[1:0]` to `BP`.
- `CFG.DW=1`: hardware byte (`OPT=001`) and half-word (`OPT=010`) lane extraction + zero/sign extension (`SB`) on loads, and byte/half-word replication on stores; `SB=1` sets `BP = {~BO, ~BO}`.
- `LOADM`/`STOREM`: uses `CR`/`MC` (`count = CR` -> `CR + 1` words total), increments address by 4 (wraps `0xFFFF_FFFC -> 0`) and absolute register by 1 (wraps `127 -> 128`, `255 -> 128`). Note: `LOADM`/`STOREM` with `count > 0` may be interrupted; `CHA/CHD/CHC` capture restart state with `ML=1` and `CR` = remaining-1.

## 7. Interrupts and traps (pp. 1-75..1-83)

- **Priority order (Figure 57, p. 1-81)**:
  1. `WARN_n` (async, unmaskable, copies CPS->OPS, sets CPS=`0x0173`, fetches ROM `0x0000_0010`)
  2. Data TLB Miss (9 User, 11 Sup) / Data TLB Protection Violation (13)
  3. Synchronous exec traps: Unaligned Access (1), Coprocessor Not Present (3), Out of Range (2), FP Exception (22), Assert, Emulation/FP/Mul/Div (`30..57`), Reserved (`24..29,39..41,56,58..63`), `EMULATE` (`64..255`)
  4. Data Access Exception (7, `DERR_n` non-coproc) / Coprocessor Exception (4, `DERR_n` coproc) — unmaskable even when `DA=1`
  5. `TRAP_n[0]` (20)
  6. `TRAP_n[1]` (21)
  7. `INTR_n[0]` (16)
  8. `INTR_n[1]` (17)
  9. `INTR_n[2]` (18)
  10. `INTR_n[3]` (19)
  11. Timer (14)
  12. Trace (15)
  13. Instruction TLB Miss (8 User, 10 Sup) / Inst TLB Protection (12) / Inst Access Exception (6, `IERR_n` unmaskable)
  14. Illegal Opcode (0) / Protection Violation (5)
- **Trap entry (Figure 55, p. 1-78)**: `OPS <= CPS`; `CPS <= (CPS & 32'h0000_C10C) | 32'h0000_0473`; if `CFG.VF==1`, read vector from `IREQ/DREQ` memory at `{VAB[31:16], 6'b0, vec[7:0], 2'b00}` (`OPT=000, MPGM=00`), jump to `{vec_word[31:2], 2'b00}` with `CPS.RE <= vec_word[1]`; if `CFG.VF==0`, jump to `{VAB[31:16], vec[7:0], 8'h00}` with `CPS.RE <= CFG.RV`.
- **`IRET` / `IRETINV`**: Supervisor-only; copies `OPS` to `CPS`, invalidates BTC if `IRETINV`, resumes `PC1`/`PC0`, restarts pending single/multiple channel op if `CHC.CV==1 && CHC.NN==0`.

## 8. Memory management (pp. 1-84..1-88)

- Translation active for Instruction fetches when `CPS.PI == 0 && CPS.RE == 0`; for Data memory accesses (`CE == 0 && AS == 0`) when `CPS.PD == 0 && (CPS.SM == 0 || inst.PA == 0)`.
- Line index: `va[14:10]` (1K), `va[15:11]` (2K), `va[16:12]` (4K), `va[17:13]` (8K).
- Tag match: `VTAG[16:k]` == `va[31:15+k]` (`k=0/1/2/3` for 1/2/4/8K), `VE == 1`, `TID == (SM ? 8'h00 : MMUC.PID)`.
- On hit: updates line `Usage` bit (`U <= ~hit_set`), checks `SR/SW/SE` (if `eff_SM==1`) or `UR/UW/UE` (if `eff_SM==0`); for `LOADSET`, requires both read AND write permission. Physical addr = `{RPN[21:k], va[9+k:0]}`; `DREQT[0]` / space = `IO`; `MPGM[1:0] = PGM[1:0]`.
- On miss: updates `LRU <= {line, word0_U, 1'b0}` (`{line[4:0], U}` as TLB reg # of Word 0 to replace) and raises TLB miss trap (8/9/10/11).

## 9. Verification strategy

- External exact Python oracle (`scripts/generate_oracle.py`) derived from the 1990 Data Book + 1987 User's Manual, with `--check-table` transcription guard covering opcode map, trap vectors, priority, and alignment tables.
- Independent-oracle + real-software regression per `AGENTS.md`: lockstep execution against `nanochess/Am29000` (`am29000.c`) running real 1997 G11 ROM code and assembled Am29000 programs (`asm/`), plus RTL-only verification for features omitted by `nanochess` (TLB/MMU, supervisor/user protection, `LOADL`/`STOREL`/`LOADSET`, `MFTLB`/`MTTLB`, arithmetic traps `ADDS/ADDU/SUBS/SUBU`, external interrupts/traps/timer/trace/WARN, and full 3-bus simple/pipelined/burst/BINV/BREQ/BGRT channel protocols).
- Formal verification (`formal/amd_am29000.sby` + `formal/amd_am29000_props.sv`) and Yosys synthesis (`scripts/run_synth.sh`).

## 10. Assumption ledger

- `ASSUMPTION-01`: **Power-on / unreset storage**: Datasheet states GPRs, unreset SPRs, TLB, and BTC are undefined after reset; RTL initializes them to zero at `rst_n == 0` for deterministic simulation and formal verification (only `CPS`, `CFG.CD`, `CFG.DW`, `CHC.CV` have architecturally mandated reset values).
- `ASSUMPTION-02`: **Clocking**: `INCLK`/`SYSCLK`/`PWRCLK` are modeled via a single synchronous rising-edge `clk` input driving processor state, matching the repository's synchronous verification harness convention (`rst_n` active-low mapped to `RESET_n`).
- `ASSUMPTION-03`: **Pad split for three-state/bidirectional pins**: Bidirectional `D[31:0]` is modeled with `d_in`, `d_out`, `d_oe`; three-state channel outputs include explicit `bus_oe` / `test_n` output-enable gating so Verilator and Yosys remain clean without `inout`/`z` drivers inside the core.
- `ASSUMPTION-04`: **Processor Release Level (`CFG.PRL`)**: Read-only `8'h00` per 1987 User's Manual p. 3-13.
- `ASSUMPTION-05`: **Data-bus pipelining / slave response timing**: `I[31:0]` and `D[31:0]` sampled synchronously on rising `clk`; `IBREQ_n`/`DBREQ_n` driven synchronously at cycle boundaries.
- `ASSUMPTION-06`: **MSERR_n comparison**: Compares internal driven channel outputs against external loopback observation inputs when enabled (`~test_n && ~bgrt_n`), asserting `mserr_n == 0` on mismatch; tied inactive when no external loopback mismatch is injected.
- `ASSUMPTION-07`: **1990 Data Book Rev. C vs 1987 UM opcode discrepancy**: Emulation/FP opcodes follow 1990 Data Book Rev. C Figure 54 (`0xD7 EMULATE`, `0xDE/DF MULTM/U`, `0xE4..E6 CONVERT/SQRT/CLASS`, `0xEE/EF FGE/DGE`, `0xF8` reserved, `0xF9 FDMUL`), matching both the Rev. C contract of record and the G11 ROM binaries.
- `ASSUMPTION-08`: **Unimplemented `nanochess` instructions/bugs**: Where `nanochess/am29000.c` omits traps (`ADDS/ADDU/SUBS/SUBU`), omits `SUB` borrow carry-in (`ALU(a,-b,0)` vs `a+~b+1`), has `ASGTU` `>=` instead of `>`, adds Am29050 `0x05 CONSTHZ`/`0xAA ORN`, or uses `0xFC` simulator hook, the RTL follows the AMD datasheet contract and documents the divergence explicitly in differential/real-software harnesses.
