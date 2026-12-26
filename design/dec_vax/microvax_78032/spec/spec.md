# MicroVAX 78032 (`DC333`) CPU Specification

## 1. Purpose and Scope

Synthesizable SystemVerilog model of the DEC MicroVAX 78032 (`DC333` /
`78032-GA`) 32-bit VAX microprocessor implementing the MicroVAX subset kernel
instruction set, all 21 VAX addressing modes, 512-byte demand-paged memory
management with an 8-entry translation buffer, 8-byte instruction prefetch
buffer, SCB exception/interrupt handling (including SCB `0xC8` emulated
instruction traps), and coprocessor interface to the MicroVAX 78132 (`DC337`).

Primary normative sources:
- DEC *VAX Architecture Reference Manual* (`EY-3459E-DP`, 1987), Chapters 1–8, 10–11.
- Dobberpuhl, Supnik, & Witek, *The MicroVAX 78032 Chip, A 32-Bit Microprocessor*, *Digital Technical Journal*, 1(2), March 1986, pp. 13–24.
- DEC *KA630-AA CPU Module User's Guide* (`EK-KA630-UG-001`, February 1986).

## 2. Programmer-Visible State

- **General registers:** `R0`–`R15` (32-bit little-endian; `R12=AP`, `R13=FP`, `R14=SP`, `R15=PC`).
- **Processor Status Longword (`PSL`):**
  - `[3:0]`: `C(0)`, `V(1)`, `Z(2)`, `N(3)`
  - `[4]`: `T` (trace enable), `[5]`: `IV` (integer overflow trap enable), `[6]`: `FU` (floating underflow trap enable), `[7]`: `DV` (decimal overflow trap enable)
  - `[20:16]`: `IPL` (0–31), `[23:22]`: `PRVMOD`, `[25:24]`: `CURMOD` (`0=K, 1=E, 2=S, 3=U`), `[26]`: `IS` (interrupt stack), `[27]`: `FPD` (first part done), `[30]`: `TP` (trace pending), `[31]`: `CM` (compatibility mode — always 0 on MicroVAX; setting via `REI` faults).
- **Stack pointers:** `KSP`, `ESP`, `SSP`, `USP`, `ISP` (`R14` mirrors the active stack selected by `{IS, CURMOD}`).

## 3. MicroVAX Internal Processor Registers (IPRs)

| IPR | Name | Access | Notes |
| ---: | --- | --- | --- |
| `0`–`4` | `KSP`, `ESP`, `SSP`, `USP`, `ISP` | R/W | Active stack mirrored in `R14` |
| `8`–`13` | `P0BR`, `P0LR`, `P1BR`, `P1LR`, `SBR`, `SLR` | R/W | Page table base/length registers (`P0BR`/`P1BR`/`SBR` longword-aligned) |
| `16` | `PCBB` | R/W | Process Control Block Base (physical, longword-aligned) |
| `17` | `SCBB` | R/W | System Control Block Base (physical, 512-byte page-aligned) |
| `18` | `IPL` | R/W | Interrupt Priority Level (`[4:0]`) |
| `19` | `ASTLVL` | R/W | Async System Trap level (`[2:0]`, `0..4`, `4=none`) |
| `20` | `SIRR` | W | Software Interrupt Request Register (sets bit `level` in `SISR` for `1..15`) |
| `21` | `SISR` | R/W | Software Interrupt Summary Register (`[15:1]`) |
| `24` | `ICCS` | R/W | Interval clock control/status (bit 6 IE) |
| `56` | `MAPEN` | R/W | Memory Management Enable (bit 0) |
| `57` | `TBIA` | W | Invalidate all 8 TB entries |
| `58` | `TBIS` | W | Invalidate TB entry matching `va[31:9]` |
| `62` | `SID` | R | System ID = `0x08000001` (MicroVAX 78032 / KA630) |
| `63` | `TBCHK` | W | Sets `PSW<V>` if `va[31:9]` hits TB |

## 4. Addressing Modes (All 21 VAX Modes)

- `0x0`–`0x3`: Short literal (6-bit integer `0..63`, or 6-bit floating literal for `F/D/G`)
- `0x4`: Indexed `[Rx]` (scales index register by operand byte size `1/2/4/8`; illegal base/index combinations fault reserved addressing mode)
- `0x5`: Register `Rn`
- `0x6`: Register deferred `(Rn)`
- `0x7`: Autodecrement `-(Rn)`
- `0x8`: Autoincrement `(Rn)+` (and Immediate `#imm` when `Rn=PC`)
- `0x9`: Autoincrement deferred `@(Rn)+` (and Absolute `@#addr` when `Rn=PC`)
- `0xA`/`0xB`: Byte displacement / deferred (`B^disp(Rn)`, `@B^disp(Rn)`, PC-rel when `Rn=PC`)
- `0xC`/`0xD`: Word displacement / deferred (`W^disp(Rn)`, `@W^disp(Rn)`, PC-rel when `Rn=PC`)
- `0xE`/`0xF`: Long displacement / deferred (`L^disp(Rn)`, `@L^disp(Rn)`, PC-rel when `Rn=PC`)

All register modifications (`-(Rn)`, `(Rn)+`) are logged in a rollback list so
faults (TNV, ACV, reserved operand) restore GPRs and `PC` cleanly before taking
the SCB exception.

## 5. Memory Management (MMU + 8-Entry TB)

- **Page size:** 512 bytes (`va[8:0]` offset, `vpn = va[31:9]`).
- **Regions:** `va[31:30]`: `00 = P0`, `01 = P1` (grows down: invalid if `vpn[20:0] < P1LR`), `10 = S0` (single-level physical table at `SBR`), `11 = S1` (always length violation fault).
- **2-level translation:** For `P0`/`P1`, the PTE virtual address in `S0` space is translated via `S0` first; `S0` faults abort with `ACV`/`TNV` (`PTE_REF` bit set in fault parameter).
- **PTE format:** `[31]` `V` (valid), `[30:27]` `PROT` (4-bit VAX K/E/S/U access code), `[26]` `M` (modify — updated in memory on write if `M=0`), `[20:0]` `PFN` (`pa = {PFN, va[8:0]}`, 30-bit physical address space on MicroVAX II / 1 GB).
- **Translation Buffer (TB):** 8-entry fully associative cache of `{valid, vpn, pfn, prot, m}`. Flushed by `TBIA` or selectively by `TBIS`. `MAPEN=0` bypasses translation (`pa = {2'b0, va[29:0]}`).

## 6. Kernel Subset Instruction Set vs Emulated Trap

### Implemented in Hardware
- **Integer / Logical:** `ADD{B,W,L}{2,3}`, `ADWC`, `SUB{B,W,L}{2,3}`, `SBWC`, `INC{B,W,L}`, `DEC{B,W,L}`, `MUL{B,W,L}{2,3}`, `DIV{B,W,L}{2,3}`, `EMUL`, `EDIV`, `MNEG{B,W,L}`, `MCOM{B,W,L}`, `BIS{B,W,L}{2,3}`, `BIC{B,W,L}{2,3}`, `XOR{B,W,L}{2,3}`, `BIT{B,W,L}`, `CMP{B,W,L}`, `TST{B,W,L}`, `MOV{B,W,L,Q}`, `CLR{B,W,L,Q}`, `CVT{BW,BL,WL,WB,LB,LW}`, `MOVZ{BW,BL,WL}`, `MOVA{B,W,L,Q}`, `PUSHA{B,W,L,Q}`, `PUSHL`, `ASHL`, `ASHQ`, `ROTL`, `INDEX`, `ADAWI`.
- **Variable-length bit fields:** `EXTV`, `EXTZV`, `INSV`, `CMPV`, `CMPZV`, `FFS`, `FFC`.
- **Control flow & loops:** `BRB`, `BRW`, `JMP`, `BNEQ/BEQL/BGTR/BLEQ/BGEQ/BLSS/BGTRU/BLEQU/BVC/BVS/BCC/BCS`, `BLBS`, `BLBC`, `BB{S,C}`, `BB{S,C}{S,C}`, `BB{S,C}I`, `BBCCI`, `AOBLSS`, `AOBLEQ`, `SOBGEQ`, `SOBGTR`, `ACB{B,W,L,F,D,G}`, `CASE{B,W,L}`.
- **Subroutines & calls:** `BSBB`, `BSBW`, `JSB`, `RSB`, `CALLG`, `CALLS`, `RET`, `PUSHR`, `POPR`.
- **Character strings (kernel subset):** `MOVC3`, `MOVC5`.
- **Queues:** `INSQUE`, `REMQUE`, `INSQHI`, `INSQTI`, `REMQHI`, `REMQTI`.
- **Privileged / system / exception:** `HALT`, `NOP`, `BPT`, `XFC`, `BUGW`, `BUGL`, `CHMK`, `CHME`, `CHMS`, `CHMU`, `REI`, `LDPCTX`, `SVPCTX`, `MTPR`, `MFPR`, `PROBER`, `PROBEW`, `MOVPSL`, `BISPSW`, `BICPSW`.
- **Floating point (`F`, `D`, `G` via `dec_78132`):** `ADD/SUB/MUL/DIV{F,D,G}{2,3}`, `CMP{F,D,G}`, `TST{F,D,G}`, `MOV{F,D,G}`, `MNEG{F,D,G}`, `CLR{F,D,G}` (same encoding as `L`/`Q`), `CVT*`, `CVTR*L`, `EMOD{F,D,G}`, `POLY{F,D,G}`, `ACB{F,D,G}`.

### MicroVAX Emulated-Instruction Trap (SCB `0xC8`)
Excluded commercial/decimal/extended-string/H_floating opcodes (`MOVTC`, `MOVTUC`,
`CMPC3`, `CMPC5`, `LOCC`, `SKPC`, `SCANC`, `SPANC`, `MATCHC`, `ADDP*`, `SUBP*`,
`MULP`, `DIVP`, `CMPP*`, `CVTPL/LP/PS/SP/PT/TP`, `ASHP`, `MOVP`, `EDITPC`,
`CRC`, `H_floating` `0xFD` group) raise SCB vector `0xC8` (Emulated Instruction)
with the VAX ARM Ch. 11 exception frame.

## 7. SCB Vectors Used

- `0x10`: Reserved/illegal or privileged instruction fault (e.g., `HALT` in non-kernel mode)
- `0x14`: `XFC` (extended function call)
- `0x18`: Reserved operand fault (also floating reserved operand)
- `0x1C`: Reserved addressing mode fault
- `0x20`: Access Control Violation (`ACV`)
- `0x24`: Translation Not Valid (`TNV`)
- `0x28`: Trace fault (`T`/`TP`)
- `0x2C`: Breakpoint (`BPT`)
- `0x34`: Arithmetic trap/fault (`1`=int ovf, `2`=int div0, `8`=flt ovf fault, `9`=flt div0 fault, `10`=flt uvf fault)
- `0x40`–`0x4C`: `CHMK`, `CHME`, `CHMS`, `CHMU`
- `0x84`–`0xBC`: Software interrupts `IPL 1..15` (`0x80 + level*4`)
- `0xC8`: Emulated instruction (MicroVAX subset)
- External hardware interrupts use supplied `irq_vec[9:0]` when `irq_level > PSL<IPL>`.

## 8. Assumption Ledger

| ID | Behavior | Assumption | Verification |
| --- | --- | --- | --- |
| `A-CPU-1` | External DAL multiplexed pins | Abstracted to synchronous `dal_req/wr/lock/addr/wdata/be/ack/rdata/err` bus | Wait-state stress (`+wait=0`, `+wait=2`) |
| `A-CPU-2` | Microcode cycle counts | Functional multi-cycle FSM; exact architectural state at every instruction boundary | SIMH `vax` differential comparison |
| `A-CPU-3` | `SID` value | Returns `0x08000001` (MicroVAX II / KA630) | Directed `MFPR #62` check |
| `A-CPU-4` | `INSQHI`/`INSQTI`/`REMQHI`/`REMQTI` interlocked queues | `dal_lock` asserted across read-modify-write sequences (single-CPU model) | Directed queue tests vs SIMH |
| `A-CPU-5` | `PSL` `FPD` mid-instruction interrupt on `MOVC3`/`MOVC5` | `MOVC3`/`MOVC5` execute atomically in micro-FSM (interrupts sampled between instructions); documented limit | Directed `MOVC3`/`MOVC5` tests vs SIMH |
| `A-CPU-6` | Emulated opcode `0xC8` frame | Saves opcode, `orig_pc`, specifier operands, `old_psl`, `next_pc` matching `EY-3459E-DP` Ch. 11 | Directed SCB `0xC8` test vs SIMH |
| `A-CPU-7` | `HALT` in Kernel mode | Asserts `halted=1` with `commit_pc` = address of `HALT` (and `PC = halt_addr + 1`) | Exact halt-PC check in every SIMH test |
| `A-CPU-8` | `CALLS`/`CALLG` SPA field and mask | Exact `EY-3459E-DP` Ch. 3 frame including `spa = SP[1:0]`, `mask[11:0]`, `DV`/`IV` override from entry mask `[15:14]` | Recursive Fib/Quicksort vs SIMH |
