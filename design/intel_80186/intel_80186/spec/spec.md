# Intel 80186 Specification

## 1. Scope and Primary Authority

This design implements the **Intel 80186** (iAPX 186) embedded high-integration 16-bit microprocessor in synthesizable SystemVerilog (IEEE 1800-2017): an enhanced 8086-compatible execution unit, an integrated Peripheral Control Block (PCB) housing the clock/ready generator, chip-select and wait-state logic, three 16-bit timers, a two-channel DMA controller, and a programmable interrupt controller (Master and Slave/iRMX 86 modes), together with a native 16-bit multiplexed local bus controller (`intel_80186_chip`).

**Primary Technical Authorities:**
1. Intel *80186/80188 High-Integration 16-Bit Microprocessors Data Sheet*, Order No. `272430-002` (November 1994).
2. Intel *AP-186: Introduction to the 80186 Microprocessor*, Order No. `210973-001` (March 1983).
3. Intel *M80C186 CHMOS High Integration 16-Bit Microprocessor Data Sheet*, Order No. `270500-008` (November 1993).
4. Intel *80C186EA/80C188EA Microprocessor User's Manual*, Order No. `270950-003` and Data Sheet `272432-005` (PCB Master and Slave register maps).

`intel_80186_chip` models complete clock/bus phases (`T1`, `T2`, `T3`, `Tw`, `T4`, `Ti`) referenced to `CLKOUT` (`X1 / 2`) with explicit output-enable ports (`*_oe_o`) representing high-impedance pin states during `HOLD`/`HLDA` and `INTA#`. Analog crystal startup, pad drive currents, and transistor propagation delays are outside scope. Instruction scheduling and multi-cycle EU/BIU overlap are functional rather than clock-for-clock silicon identical, while all architectural states, interrupt/exception return addresses, bus phase protocols, and integrated peripheral semantics follow the contract below.

---

## 2. CPU Programming Model and Reset State

### 2.1 Registers and Addressing
- **General Registers:** `AX, CX, DX, BX, SP, BP, SI, DI` (16-bit), with `AL/AH, CL/CH, DL/DH, BL/BH` byte aliases.
- **Segment Registers:** `ES` (0), `CS` (1), `SS` (2), `DS` (3). Default segment selection: stack ops & `BP` effective addresses use `SS`, string destinations (`DI` in `MOVS`/`STOS`/`SCAS`/`CMPS`/`INS`) use `ES`, instruction fetch uses `CS`, all other data accesses default to `DS`.
- **Pointer and Status:** `IP` (16-bit, wraps mod $2^{16}$) and `FLAGS` (`CF[0], PF[2], AF[4], ZF[6], SF[7], TF[8], IF[9], DF[10], OF[11]`; upper bits `15:12` fixed `4'hF`, reserved bits normalized to `F002h`).
- **Physical Address:** `(segment << 4) + offset` truncated to 20 bits (`1 MiB`, `00000h–FFFFFh`). I/O space is 16-bit linear (`64 KiB`, `0000h–FFFFh`). Little-endian byte ordering applies throughout.

### 2.2 Reset Initialization (Intel `270500-008` Table 5 & `272430-002`)
Synchronized active-low `res_n_i` generates active-high `reset_o` and initializes:
- `FLAGS = F002h`, `IP = 0000h`, `CS = FFFFh`, `DS = ES = SS = 0000h`, `GPR[0..7] = 0000h` (first fetch at `FFFF0h`).
- `RELREG (FEh) = 20FFh` (PCB at I/O `FF00h–FFFFh`, Master mode, `ET = 0`).
- `UMCS (A0h) = FFFBh` (`UCS#` active for `FFC00h–FFFFFh`, 3 wait states + external `READY`); `LMCS`/`PACS`/`MMCS`/`MPCS` inactive until written.
- Timers: `EN = 0`; Timer 0 & Timer 1 `RIU = 0`, `ALT = 1` (`0002h` -> `TMR OUT 0/1` HIGH); Timer 2 control = `0000h`.
- DMA 0 & DMA 1: `ST/STOP = 0`, active transfers aborted.
- PIC: Master mode, `PRIMSK = 0007h`, `INSERV = 0000h`, `REQST = 0000h`, `INTSTS = 0000h`, all source control registers = `000Fh` (`MSK=1`, `PR=7`, `LTM=0`, `C=0`, `SFNM=0`).
- Bus pins during `RESET`: `HLDA = 0`, `ALE = 0`, `RD#/WR#/DEN#/LOCK#/S2:0` driven inactive HIGH then tri-stated, chip selects driven inactive HIGH; `RD#/QSMD#` sampled at reset release (`0` enables Queue Status Mode).

---

## 3. CPU Instruction Set and 80186 Architectural Deltas vs 8086

Implements the full Intel 8086 documented instruction set plus all **10 Intel 80186 instruction extensions** and architectural behavioral changes:

| Feature / Opcode | Intel 80186 Behavior | Source |
|---|---|---|
| `60h` `PUSHA` | Pushes `AX, CX, DX, BX, pre-PUSHA SP, BP, SI, DI` (16 bytes onto `SS:SP`). | AP-186 App. H |
| `61h` `POPA` | Pops `DI, SI, BP, (discard 2 bytes), BX, DX, CX, AX`. | AP-186 App. H |
| `62h /r` `BOUND r16, m16&16` | If `mod == 3`, raises `#UD` (Type 6). Else reads signed `low = [ea]`, `high = [ea+2]`; if `$signed(r16) < low \|\| $signed(r16) > high`, raises Type 5 exception. | `270500-008` p.16 |
| `68h iw`, `6Ah ib` `PUSH imm` | `68h` pushes 16-bit immediate; `6Ah` sign-extends 8-bit immediate to 16 bits and pushes. | `272430-002` p.27 |
| `69h /r iw`, `6Bh /r ib` `IMUL` | Signed 16x16->32 multiply of `r/m16` and `imm16` (or `sign_ext(imm8)`), writes low 16 bits to `reg`; sets `CF=OF` iff upper 16 bits are not sign-extension of bit 15. | AP-186 App. H |
| `6Ch`/`6Dh` `INSB`/`INSW` | Reads byte/word from I/O port `DX` to `ES:[DI]` (ignores segment override for `ES:DI`), updates `DI` by `±1`/`±2` per `DF`; supports `REP`/`REPNE`. | AP-186 App. H |
| `6Eh`/`6Fh` `OUTSB`/`OUTSW` | Reads byte/word from `seg:[SI]` (`DS` overridable by prefix) and writes to I/O port `DX`, updates `SI` by `±1`/`±2` per `DF`; supports `REP`/`REPNE`. | AP-186 App. H |
| `C0h /r ib`, `C1h /r ib` Shifts | Byte (`C0h`) / word (`C1h`) shift/rotate by `imm8 & 1Fh`; count 0 preserves value & flags; `/6` aliases `/4` (`SHL/SAL`). | `272430-002`, `270500-008` |
| `C8h iw ib` `ENTER` | `level = ib & 1Fh`; push `BP`; `frame = SP`; if `level > 0`, for `1..level-1` copy `[SS:BP-2*i]` then push `frame`; `BP = frame`; `SP -= iw`. | AP-186 App. H |
| `C9h` `LEAVE` | `SP = BP`; `BP = pop()`. | AP-186 App. H |
| `D2h`/`D3h` & `/6` Shift Mask | Shift count masked with `5'h1F` (0..31); count 0 leaves operand & flags unchanged; `/6` = `SHL/SAL` on `C0–C1`, `D0–D3`. | AP-186 §9.3 |
| `PUSH SP` (`54h`, `FFh /6` SP) | Matches 8086/80186 hardware: pushes already-decremented `SP - 2` (changed only on 80286+). | Compatibility notes |
| `IDIV` Quotient Range | Signed division accepts `-128..+127` (8-bit) and `-32768..+32767` (16-bit); `-128` (`80h`) and `-32768` (`8000h`) succeed without Type 0 exception. | Intel 186 docs |
| `#UD` Unused Opcode (Type 6) | `0Fh`, `63h–67h`, `F1h`, `FEh /2–/7`, `FFh /7`, `8Eh` when `reg[1:0]==1` (`MOV CS`), and `mod==3` on `62h`, `8Dh`, `C4h`, `C5h`, `FFh /3, /5` trigger Type 6 exception. | `270500-008` Table 4 |
| `ESC` (`D8h–DFh`) & Type 7 | If `RELREG[15] (ET) == 1`, executes Type 7 exception with saved `CS:IP` pointing to `ESC` or its immediately preceding segment override prefix. If `ET == 0`, performs dummy EA read (if memory) and asserts `esc_valid_o`. | `270500-008` p.15–16 |
| Interrupted `REP` String | Pushes `CS:IP` pointing to the **first prefix byte** (including segment override/`LOCK`/`REP`), fixing the 8086 lost-prefix quirk. | `210973-001` §9.3 |
| Exception Return IP | Type 7 (`ESC` trap) saves `ESC`/prefix IP. Types 0 (`DIV/IDIV/AAM`), 3, 4 (`INTO`), 5 (`BOUND`), 6 (`#UD`) save **next-instruction IP** (`270500-008` p.15). | `270500-008` p.15 |
| `LOCK#` Bus Timing | Asserts LOW starting at `T1` of the first data cycle of the `LOCK`-prefixed instruction and releases after completion; inhibits prefetching, DMA, and `HOLD`. | AP-186 §3.1.6.4 |

---

## 4. Peripheral Control Block (PCB) and Integrated Peripherals

### 4.1 PCB Addressing and Relocation (`RELREG`, offset `FEh`)
- **Reset:** `20FFh` -> `M/IO = 0` (I/O space), `BASE = FF00h–FFFFh`, `SLAVE/MASTER = 0` (Master mode), `ET = 0`.
- **Format:** `[15] ET` (ESC trap), `[14] SLAVE/MASTER` (1 = iRMX 86 Slave mode), `[13]` reserved (reads `1`), `[12] M/IO` (1 = 20-bit Memory space, 0 = 16-bit I/O space), `[11:0] R19..R8` (upper 12 bits of Memory base; bits `7:0` select I/O `A15:8`).
- **Bus Visibility:** Every CPU bus cycle matching the programmed 256-byte PCB block is still driven externally (`ALE`, `AD`, `RD#/WR#`, `DT/R#`, `DEN#`, `S2:0`), while the internal register file responds at **0 wait states**, ignoring external `AD_i` and external `ARDY`/`SRDY` (`272430-002` p.10). DMA cycles do **not** hit internal PCB registers.

### 4.2 PCB Register Map (Even Byte Offsets `00h–FEh`)

**Interrupt Controller (`20h–3Eh`):**

| Offset | Master Mode (`RELREG[14]=0`) | Slave / iRMX 86 Mode (`RELREG[14]=1`) |
|---|---|---|
| `20h` | Reserved (`0000h`) | `INTVEC` — bits `[7:3]` upper 5 vector bits (`00h` reset) |
| `22h` | `EOI` (WO) — `[15] NSPEC`, `[4:0] S4:0` vector type | `EOI` (WO) — `[2:0]` encoded priority level to clear |
| `24h` | `POLL` (RO) — `{INTREQ, 10'b0, S4:0}`; acks highest pending IRQ | Reserved (`0000h`) |
| `26h` | `POLLSTS` (RO) — non-destructive `{INTREQ, 10'b0, S4:0}` | Reserved (`0000h`) |
| `28h` | `IMASK` — `[7:4]=INT3..0`, `[3:2]=DMA1..0`, `[0]=TMR` (reset `00FDh`) | `IMASK` — `[5:4]=T2..T1`, `[3:2]=DMA1..0`, `[0]=T0` |
| `2Ah` | `PRIMSK` — `[2:0]` priority threshold (reset `0007h`) | `PRIMSK` — `[2:0]` priority threshold (reset `0007h`) |
| `2Ch` | `INSERV` — R/W in-service bitmask (same bit map as `IMASK`) | `INSERV` — R/W in-service bitmask (Slave map) |
| `2Eh` | `REQST` — `[3:2]` R/W for DMA, `[7:4]` R/W (level) or RO external, `[0]` OR of `INTSTS[2:0]` | `REQST` — same for Slave map |
| `30h` | `INTSTS` — `[15] DHLTH` (set on NMI, halts DMA), `[2:0] TMR2..0` pending | `INTSTS` — `[15] DHLTH`, `[2:0] TMR2..0` pending |
| `32h` | `TCUCON` — `[3] MSK`, `[2:0] PR2:0` (reset `000Fh`) | `T0INTCON` — `[3] MSK`, `[2:0] PR2:0` (reset `000Fh`) |
| `34h` | `DMA0CON` — `[3] MSK`, `[2:0] PR2:0` (reset `000Fh`) | `DMA0CON` — same |
| `36h` | `DMA1CON` — `[3] MSK`, `[2:0] PR2:0` (reset `000Fh`) | `DMA1CON` — same |
| `38h` | `I0CON` — `[6] SFNM`, `[5] C`, `[4] LTM`, `[3] MSK`, `[2:0] PR` (reset `000Fh`) | `T1INTCON` — `[3] MSK`, `[2:0] PR2:0` (reset `000Fh`) |
| `3Ah` | `I1CON` — `[6] SFNM`, `[5] C`, `[4] LTM`, `[3] MSK`, `[2:0] PR` (reset `000Fh`) | `T2INTCON` — `[3] MSK`, `[2:0] PR2:0` (reset `000Fh`) |
| `3Ch` | `I2CON` — `[4] LTM`, `[3] MSK`, `[2:0] PR` (reset `000Fh`) | Reserved (`0000h`) |
| `3Eh` | `I3CON` — `[4] LTM`, `[3] MSK`, `[2:0] PR` (reset `000Fh`) | Reserved (`0000h`) |

**Master Vectors (`Table 4`):** Timer 0 = `08h` (sub-pri 2A), DMA 0 = `0Ah`, DMA 1 = `0Bh`, INT0 = `0Ch`, INT1 = `0Dh`, INT2 = `0Eh`, INT3 = `0Fh`, Timer 1 = `12h` (sub-pri 2B), Timer 2 = `13h` (sub-pri 2C). Tie-breaking across equal `PR2:0`: internal sources (`Timer > DMA0 > DMA1`) precede external (`INT0 > INT1 > INT2 > INT3`), matching default hardware priority ordering; timers tie-break strictly `T0 > T1 > T2`.
**Slave Vectors:** `{INTVEC[7:3], src_id[2:0]}` where `src_id`: `0`=Timer 0, `2`=DMA 0, `3`=DMA 1, `4`=Timer 1, `5`=Timer 2. External master handshakes via `INT3/IRQ` (output HIGH), `INT1/SELECT` (chip select HIGH), and `INT2/INTA#` (active LOW strobe); `INT0` connects directly to the CPU external `INTR` path.

**Timers (`50h–66h`):**
- Timer 0: `50h T0CNT`, `52h T0CMPA`, `54h T0CMPB`, `56h T0CON` (reset `0002h`).
- Timer 1: `58h T1CNT`, `5Ah T1CMPA`, `5Ch T1CMPB`, `5Eh T1CON` (reset `0002h`).
- Timer 2: `60h T2CNT`, `62h T2CMPA`, `64h` Reserved, `66h T2CON` (`ALT,EXT,P,RTG,RIU` hardwired `0`, reset `0000h`).
- Mode/Control bits: `[15] EN` (updated only when write sets `[14] INH=1`), `[14] INH` (WO, reads `0`), `[13] INT`, `[12] RIU` (RO, cleared when `ALT=0`), `[5] MC` (sticky maxcount flag, cleared by software write `0`), `[4] RTG`, `[3] P` (Timer 2 prescale), `[2] EXT` (external `TMR IN` rising edge), `[1] ALT` (dual Maxcount A/B), `[0] CONT` (continuous). Internal base clock = `CLKOUT / 4`. Maxcount value `0000h` represents $2^{16} = 65536$ counts. `TMR OUT 0/1` reset HIGH (`ALT=1`), reflect `MAXA` (`1`) / `MAXB` (`0`) when `ALT=1`, and pulse LOW for 1 `CLKOUT` cycle upon maxcount when `ALT=0`.

**Chip Selects and Ready (`A0h–A8h`):**
- `A0h UMCS`: reset `FFFBh` (`data | C038h`), active on memory accesses when `addr[19:10] >= UMCS[15:6]`.
- `A2h LMCS`: inactive until written (`(data & 3FFFh) | 0038h`), active on memory accesses when `addr[19:10] <= {2'b00, LMCS[13:6]}`.
- `A4h PACS`: inactive until BOTH `PACS` and `MPCS` written (`data | 0038h`), sets 1 KB-aligned base `[15:6]` (`A19:10`) for 7 contiguous 128-byte blocks `PCS0#–PCS6#`; `[2:0]` sets wait states/READY for `PCS0#–PCS3#`.
- `A6h MMCS`: inactive until BOTH `MMCS` and `MPCS` written (`data | 01F8h`), sets base `[15:9]` (`A19:13`) and `[2:0]` wait states/READY for `MCS0#–MCS3#`.
- `A8h MPCS`: `data | 8038h`; `[14:8]` `M6..M0` one-hot total MCS block size (`M0`=8K .. `M6`=512K, divided into 4 equal `MCS0#–3#` quadrants); `[7] EX` (`1` = `PCS5#/PCS6#`, `0` = latched `A1/A2`); `[6] MS` (`1` = PCS in Memory space, `0` = I/O space); `[2:0]` wait states/READY for `PCS4#–PCS6#`.
- Wait/Ready control `R[2:0]`: `R[1:0]` inserts `0..3` internal `Tw` states; `R[2]=1` completes immediately without external `ARDY`/`SRDY`, whereas `R[2]=0` requires external `READY` after internal waits elapse. Active for both CPU and DMA cycles, inactive during `INTA#`, **not** floated during `HOLD`/`HLDA`.

**DMA Controller (`C0h–DAh`):**
- Channel 0: `C0h D0SRCL`, `C2h D0SRCH[3:0]`, `C4h D0DSTL`, `C6h D0DSTH[3:0]`, `C8h D0TC`, `CAh D0CON`.
- Channel 1: `D0h D1SRCL`, `D2h D1SRCH[3:0]`, `D4h D1DSTL`, `D6h D1DSTH[3:0]`, `D8h D1TC`, `DAh D1CON`.
- `DxCON`: `[15] D_M/IO`, `[14] D_DEC`, `[13] D_INC`, `[12] S_M/IO`, `[11] S_DEC`, `[10] S_INC`, `[9] TC` (stop when `TC == 0`), `[8] INT` (interrupt on terminal count), `[7:6] SYN` (`00`=unsync, `01`=source sync `DRQ`, `10`=dest sync `DRQ`), `[5] P` (priority, equal alternates), `[4] TDRQ` (Timer 2 trigger), `[3]=0`, `[2] CHG/NOCHG` (WO, updates `ST/STOP`), `[1] ST/STOP`, `[0] B/W` (`1`=16-bit word on 80186). `INTSTS[15] (DHLTH) == 1` suspends DMA transfers until cleared by software. Odd-address word DMA runs a 2-byte fetch followed by a 2-byte store cleanly without crossing PCB.

---

## 5. Native 68-Pin Digital Interface (`intel_80186_chip`)

All pin outputs update synchronously on `CLKOUT` transitions (`clk_en` inside `X1/2` clocking) with explicit active-high output-enable signals (`*_oe_o`) representing tri-state behavior during `HOLD`/`HLDA` and bus turnaround:
- **Clocks & Reset:** `x1_i`, `clkout_o`, `res_n_i`, `reset_o`
- **Address/Data & Control:** `ad_i[15:0]`, `ad_o[15:0]`, `ad_oe_o`, `a_s_o[3:0]` (`A19:16` during T1, `{s6_dma, 3'b000}` during T2–T4), `a_s_oe_o`, `bhe_s7_n_o`, `bhe_s7_oe_o`, `s_n_o[2:0]`, `s_oe_o`, `ale_qs0_o`, `rd_qsmd_n_i`, `rd_n_o`, `rd_oe_o`, `wr_qs1_n_o`, `wr_oe_o`, `den_n_o`, `den_oe_o`, `dt_r_o`, `dt_r_oe_o`, `lock_n_o`, `lock_oe_o`, `ctrl_oe_o`
- **Ready & Arbitration:** `ardy_i`, `srdy_i`, `hold_i`, `hlda_o`, `test_n_i`
- **Interrupts / DMA / Timers:** `nmi_i`, `int_i[3:0]`, `inta_n_o[1:0]`, `inta_oe_o[1:0]`, `irmx_irq_o`, `irmx_irq_oe_o`, `drq_i[1:0]`, `tmr_in_i[1:0]`, `tmr_out_o[1:0]`
- **Chip Selects:** `ucs_n_o`, `lcs_n_o`, `mcs_n_o[3:0]`, `pcs_n_o[4:0]`, `pcs5_a1_o`, `pcs6_a2_o`
- **Observability (Verification):** `phase_o[2:0]`, `queue_count_o[2:0]`, `regs_o[127:0]`, `segs_o[63:0]`, `ip_o[15:0]`, `flags_o[15:0]`, `retire_o`, `halted_o`, `fault_o`, `esc_valid_o`, `relreg_o[15:0]`

---

## 6. Assumption Ledger

| ID | Choice, Primary Source, and Validation |
|---|---|
| A1 | **GPR reset state:** Unspecified by Intel; deterministically reset to `0000h`. Real software initializes GPRs explicitly. |
| A2 | **EU scheduling:** Internal EU cycle counts and prefetch overlap do not replicate NMOS microcode clocks verbatim; pin-level bus T-states (`T1..T4/Tw`), `CLKOUT = X1/2`, and Timer `CLKOUT/4` cadence match datasheet contracts. |
| A3 | **Segment-offset `FFFFh` wrap:** Byte-1 of an odd-offset word at `[seg:FFFF]` accesses `[seg:0000]` in standard 16-bit segment wrap; early NMOS 80186 steppings had documented hardware errata for writes to `[seg:FFFF]` (driving bit 20 wrap instead of segment wrap), which is noted here as an explicit behavioral boundary. |
| A4 | **Unused Opcode (`#UD`, Type 6) table:** `0Fh`, `63h–67h`, `F1h`, `FEh /2–/7`, `FFh /7`, `8Eh reg[1:0]==1`, and `mod==3` forms of `62h`, `8Dh`, `C4h`, `C5h`, `FFh /3`, `FFh /5` raise INT 6; `82h`, `D6h` (`SALC`), `8Fh /1–7`, `C6h/C7h /1–7` remain decoded aliases unless explicitly unimplemented. Exception Type 6 pushes next-instruction IP per Intel `270500-008` p.15. |
| A5 | **Fault diagnostic output:** `fault_o` is a verification-only halt indicator reachable only by internal assertion/illegal state; architectural undefined opcodes execute INT 6 (`A4`) rather than stalling in `fault_o`. |
| A6 | **Undefined flags on IMUL / multi-bit shifts / DIV:** `OF/CF` follow documented rules; undefined `SF/ZF/AF/PF` on `IMUL`, `MUL`, `DIV`, `IDIV`, `ROL/ROR/RCL/RCR` with count > 1 match Intel hardware captures via external test masks, never affecting control flow or architectural state comparisons. |
| A7 | **Clock divider, ARDY synchronizer & zero-wait PCB:** In single-clock synchronous RTL clocked by `x1_i`, `clkout_o` holds LOW while `res_n_i=0` and divides `x1_i` by 2 (`clk_en_o` on `CLKOUT` falling `T`-state boundaries) once `res_n_i` rises while keeping `reset_o` HIGH for 2 `CLKOUT` periods. `ARDY` is sampled through a 1-`CLKOUT` synchronizer while `SRDY` acts combinational/direct; internal PCB accesses always terminate at 0 wait states on the external bus (datasheet p.10). |
| A8 | **Overlapping Chip Selects:** Intel states programmed chip-select regions must be mutually exclusive; if software misprograms overlapping regions, fixed precedence (`UCS > LCS > MCS > PCS`) arbitrates the wait/ready control without bus contention, verified in formal and CS unit tests. |
| A9 | **Odd/byte PCB accesses:** Intel specifies 16-bit aligned word accesses to the 256-byte PCB; on `80186`, aligned/byte PCB writes update only the addressed byte lane and unaligned words follow internal 16-bit register routing. |
| A10 | **Instruction-level oracle scope:** `SingleStepTests/8086` covers shared 8086 opcodes (with documented 80186 deltas filtered); `SingleStepTests/80286` `v1_real_mode` covers all 10 new 80186 opcodes and masked shifts (masking documented `FLAGS[15:12]` and post-instruction exception IP deltas). Peripherals and native bus signals are verified by dedicated directed/randomized/formal suites rather than third-party silicon captures. |
