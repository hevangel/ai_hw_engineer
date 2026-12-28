# Specification: Intel 80386 execution core (386DX member, shared with 386SX)

## 1. Overview

`intel_80386_core` implements the original Intel 80386 instruction set architecture. The 386DX and 386SX share this core; each chip adds its own native bus unit (32-bit and 16-bit external data bus respectively). The reference is the Intel *80386 Programmer's Reference Manual*, order 230985, cited as "PRM".

This revision implements milestones **M1 (real-address mode)**, **M2 (protected mode, including hardware task switching)**, **M3 (paging)**, **M4 (virtual-8086 mode)** and **M6/M7 (native DX and SX bus units)**:

- **Instruction set.** The complete general instruction set with 16- and 32-bit operand and address sizes (66h/67h prefixes), segment overrides, LOCK and REP/REPE/REPNE, plus the protected-mode system instructions SLDT/STR/LLDT/LTR/VERR/VERW (0F 00), LAR, LSL and ARPL.
- **Segmentation.** Real mode (base = selector × 16, cached limit and attributes kept), protected mode (descriptor loads from the GDT/LDT with the PRM 6.3 type, privilege and presence checks, accessed-bit update, null selectors, expand-down segments) and V86 mode (real-style loads with limit FFFFh, DPL 3).
- **Privilege.** CPL, conforming and nonconforming code, call gates with parameter copy and inner-level stack switch from the 386 or 286 TSS, RETF/IRET to outer levels with data-segment invalidation, IOPL for CLI/STI/POPF/IRET, the I/O permission bitmap for IN/OUT/INS/OUTS, and the CPL-0 instructions.
- **Task switching.** JMP/CALL to a TSS or task gate, task gates in the IDT and IRET with NT = 1, with 386 and 286 TSS layouts, busy bits, the back link, CR0.TS and #TS checks on the new task's segments (PRM 7.5).
- **Interrupts and exceptions.** IDT delivery through 286/386 interrupt, trap and task gates, error codes with the EXT bit, the double-fault rule and shutdown, RF in the pushed EFLAGS of faults, INTR (with an interrupt-acknowledge bus transaction) and NMI, the MOV SS/POP SS/STI interrupt shadow, and interruptible REP string instructions.
- **Paging.** Two-level page tables from CR3, a 32-entry TLB, U/S and R/W checks (supervisor accesses ignore them; the 386 has no CR0.WP), accessed and dirty bits, #PF with CR2 and error code, page-crossing accesses translated page by page before any byte is transferred, and read-modify-write operands translated for write.
- **V86 mode.** IOPL-sensitive INT n/IRET/PUSHF/POPF/CLI/STI, interrupts from V86 to a ring-0 handler (GS FS DS ES pushed and cleared), and IRET from CPL 0 back to V86 mode.
- **Bus units.** `intel_80386dx_bus` (32-bit data bus, BE3#–BE0#, BS16# dynamic bus sizing) and `intel_80386sx_bus` (16-bit data bus, 24-bit address, BHE#/BLE#), with the chip tops `intel_80386dx` and `intel_80386sx`. On the DX, a write cycle with only BE2#/BE3# active also drives D31–D16 on D15–D0 (write data duplication, datasheet 231630 section 5.4), whether or not BS16# follows; on a BS16# read with only BE2#/BE3# active, D23–D16 and D31–D24 are taken from D7–D0 and D15–D8 respectively (HRM 3.1.9).

- **Debug facilities** (PRM chapter 12): instruction breakpoints (faults at the instruction boundary, suppressed by RF), data write and read/write breakpoints (traps after the access, ending a REP iteration), the single-step trap (TF, including between REP string iterations), DR7.GD (general detect, #DB with BD), the TSS T bit (BT), DR6 status, and the interrupt shadow of MOV SS/POP SS for debug traps.
- **LOADALL** (0F 07, undocumented) with the table layout used to load physical 386EX state for the SingleStepTests captures.
- **Coprocessor interface** (2.5): the native 386–387 protocol. ESC instructions go to the 80387 as I/O cycles at 800000F8h/800000FCh, paced by PEREQ and BUSY#; ERROR# raises exception 16 (#MF) at WAIT and the numeric ESC forms. The 386 keeps the 80387's instruction and data pointers (A19). The 387 side is `design/intel_80387/intel_80387dx/src/intel_80387_cpi.sv` around the shared x87 controller (VARIANT 2).
- **Prefetch queue** (`intel_80386_pfq`, chip tops only): a 16-byte code queue between the core and the bus unit (Q1–Q4).
- **Address pipelining** (NA#) in both bus units, within a transaction and across transactions for the prefetch queue's next code read (B1).

## 2. Interfaces

### 2.1 Core port list (`intel_80386_core`)

| Port | Dir | Width | Description |
| --- | --- | --- | --- |
| `clk` | in | 1 | Core clock |
| `rst_n` | in | 1 | Active-low synchronous reset |
| `req_o` | out | 1 | Transaction request (held until `ack_i`) |
| `we_o` | out | 1 | Write |
| `io_o` | out | 1 | I/O space (port in `addr_o[15:0]`) |
| `fetch_o` | out | 1 | Code fetch |
| `inta_o` | out | 1 | Interrupt-acknowledge transaction: the read data's low byte is the vector |
| `special_o` | out | 1 | Halt (byte address 2) or shutdown (byte address 0) special cycle |
| `lock_o` | out | 1 | Hold `LOCK#` across the read and write of locked RMW, XCHG mem, descriptor updates, and page-table updates |
| `addr_o` | out | 32 | Physical byte address (after paging) |
| `size_o` | out | 3 | 1, 2, 3 or 4 bytes; any alignment. A paged access that crosses a page is two requests |
| `wdata_o` | out | 32 | Write data, byte 0 in bits 7:0 |
| `ack_i` | in | 1 | Completes the request at the rising edge |
| `rdata_i` | in | 32 | Read data for the request |
| `intr_i` | in | 1 | Maskable interrupt request (level), recognised at instruction boundaries and between REP iterations when IF = 1 |
| `nmi_i` | in | 1 | Non-maskable interrupt (rising edge); blocked from delivery until the next IRET |
| `rep_stop_i` | in | 1 | Bench control: ends a REP string instruction after the current iteration, as an interrupt would, without taking one |
| `load_i`, `load_idx_i`, `load_data_i` | in | 1/5/32 | SingleStepTests load port, one register per cycle. Index order: CR0 CR3 EAX EBX ECX EDX ESI EDI EBP ESP CS DS ES FS GS SS EIP EFLAGS DR6 DR7. A segment load sets selector and base (selector×16) and keeps the limit |
| `state_o` | out | 640 | The same 20 registers, 32 bits each |
| `dbg_load_i`, `dbg_idx_i`, `dbg_data_i` | in | 1/6/32 | Full state load port of the trace bench (fields in 2.3, plus 56 = CPL) |
| `dbg_state_o` | out | 1792 | Fields 0–55 of 2.3, 32 bits each |
| `retire_o` | out | 1 | Pulses when an instruction or an event delivery completes |
| `boundary_o` | out | 1 | Pulses when an instruction starts (after pending interrupts were checked) |
| `halted_o` | out | 1 | HLT executed |
| `shutdown_o` | out | 1 | Exception during a double-fault delivery |

### 2.2 Transaction protocol

Each request transfers 1 to 4 bytes at any physical byte address. The core keeps `req_o` and the request fields stable until a rising edge with `ack_i` high. Page-table reads and accessed/dirty updates are doubleword requests at doubleword-aligned addresses. The bus units split misaligned and wide requests into native cycles.

### 2.3 Architectural state fields

The numbering is shared by `dbg_state_o`, the trace format of `sw/bochs/rtltrace.patch` and `tb/tb_trace.cpp`.

| Fields | Content |
| --- | --- |
| 0–7 | EAX ECX EDX EBX ESP EBP ESI EDI |
| 8, 9 | EIP, EFLAGS |
| 10–15 | Selectors ES CS SS DS FS GS |
| 16–21, 22–27 | Cached base, cached byte-granular limit of the same registers |
| 28–33 | Cached attributes: [3:0] type, [4] S, [6:5] DPL, [7] P, [12] AVL, [14] D/B, [15] G, [16] valid |
| 34–36 | CR0, CR2, CR3 |
| 37–40 | GDTR base, limit; IDTR base, limit |
| 41–43, 44–47 | LDTR selector, base, limit; TR selector, base, limit, attributes |
| 48–53 | DR6, DR7, DR0–DR3 |
| 54, 55 | Instruction count (trace only); interrupt shadow |

### 2.5 Coprocessor interface

Ports: `cp_present_i` (an 80387 is fitted; the 386 samples ERROR# at reset for this), `cp_pereq_i` (PEREQ), `cp_busy_n_i` (BUSY#), `cp_error_n_i` (ERROR#). The chip tops bring these out as `cp_present_i`, `pereq_i`, `busy_n` and `error_n`. The 80387 is addressed with I/O cycles (M/IO# = 0) at 800000F8h–800000FFh; A31 drives the 387's NPS2# (A23 on the 386 SX, which addresses it at 8000F8h) and A2 drives CMD0#. These cycles bypass the I/O permission checks.

For an ESC instruction (EM = TS = 0, `cp_present_i` = 1) the core:

1. **Waits** while BUSY# is low. Then, if ERROR# is low and the instruction is not a control form (FNSTCW, FNSTSW, FNSTSW AX, FNSTENV, FNSAVE, FNCLEX, FNINIT), raises #MF (vector 16, a fault at the ESC).
2. **Probes the operand** at its first and last byte with the segment and page checks of the access, using write checks for stores. A fault is therefore taken before the 80387 sees the instruction.
3. **Sends the opcode word** with an I/O write to 800000F8h: D10–D0 = the low three opcode bits and ModR/M, D16 = 32-bit operand size, D17 = protected mode (P1). FNSTSW AX instead reads the status word from 800000F8h into AX.
4. **Transfers the operand** one doubleword at a time (a final word for 2-, 10-, 14- and 94-byte operands), each when PEREQ is high. Loads read memory and then write the data to 800000FCh; stores read 800000FCh and then write memory.
5. **Records the pointers** (A19): for a numeric instruction, the instruction pointer, CS, the 11-bit opcode, and for memory forms the operand pointer and its segment selector. Offsets are used in protected mode and linear addresses in real and V86 mode. FNINIT and FNSAVE clear them, FLDENV and FRSTOR load them from the image, and FSTENV and FSAVE store them in place of the 387's image fields (format chosen by operand size and mode).

WAIT raises #NM when MP = TS = 1; otherwise, with a coprocessor fitted, it waits while BUSY# is low, then raises #MF if ERROR# is low.

The 80387 runs concurrently with the core: the core continues after the operand transfer, and the next ESC or WAIT waits for BUSY#. Without a coprocessor, ESC completes as a no-op (A8).

The board decides where ERROR# goes. In `tb/i386_sys.sv` the bench selects one of two wirings:
- **PC/AT style** (default): ERROR# drives IRQ 13, and the 386 ERROR# input is inactive. This matches the CPU-level-3 Bochs oracle.
- **Direct** (`--error-pin`): the 387's ERROR# goes to the 386, so WAIT and ESC raise #MF. This matches Bochs at CPU level 4 with CR0.NE = 1.

### 2.4 Chip tops

`intel_80386dx` (this directory) and `intel_80386sx` (`../intel_80386sx/src`) instantiate the core, the prefetch queue `intel_80386_pfq` and `intel_80386dx_bus` or `intel_80386sx_bus`.

The prefetch queue holds up to four aligned code doublewords ahead of the core and answers its one-byte instruction fetches (A1) from them:
- **Q1.** Prefetching stops at a 4 KB page boundary. The next page's physical address is used only once the core has fetched from it.
- **Q2.** A fetch inside the window consumes the bytes before it. Any other fetch (a control transfer) flushes the queue and restarts it there; prefetches still in flight are discarded.
- **Q3.** A core memory write that overlaps the window, any I/O write, and `pf_flush_i` all flush the queue. Self-modifying code therefore sees its own writes, as on the trace oracle. On a 386, stale queued bytes can execute; the model does not reproduce that.
- **Q4.** Core data transactions have priority. A waiting data transaction blocks new prefetches and starts with a T1 once the bus has no cycle in progress. One `clk` is one bus state (T1/T2), which is two CLK2 periods; the CLK2 phase is not modelled.

| DX pin | SX pin | Description |
| --- | --- | --- |
| `ads_n` | `ads_n` | Address strobe, low in T1 |
| `a_o[31:2]`, `be_n[3:0]` | `a_o[23:1]`, `bhe_n`, `ble_n` | Address and byte enables |
| `mio_o`, `dc_o`, `wr_o` | same | Cycle definition: 000 INTA, 010 I/O read, 011 I/O write, 100 code read, 101 halt (address 2) or shutdown (address 0), 110 memory read, 111 memory write |
| `lock_n` | `lock_n` | Asserted low across INTA cycles, LOCK-prefixed RMW, XCHG mem, descriptor updates, and page-table updates (HRM 3.5.1); refuses HOLD while low. HOLD is granted between transactions and, on the DX only, between the two cycles of an unlocked misaligned transfer, but not before the second cycle that BS16# needs (HRM 3.6). The SX never splits a transfer (datasheet, HOLD latency) |
| `d_o[31:0]`, `d_oe`, `d_i[31:0]` | `d_o[15:0]`, `d_oe`, `d_i[15:0]` | Data bus (separate in/out) |
| `ready_n` | `ready_n` | Sampled at the end of each T2; high inserts a wait state |
| `bs16_n` | (none) | DX only: a 16-bit cycle. A cycle with bytes in both halves is completed by a second cycle for BE3#/BE2#; upper-half-only BS16# reads take data from D15–D0 (HRM 3.1.9) |
| `na_n` | `na_n` | Address pipelining: sampled in T2; issues the next cycle early: the next cycle of the same transaction, or the prefetch queue's next code read at the end of a transaction (B1) |
| `pereq_i`, `busy_n`, `error_n` | same | Coprocessor PEREQ, BUSY#, ERROR# (2.5) |
| `pf_flush_i` | same | Model port: the bench's external memory updates flush the prefetch queue (Q3) |
| `hold`, `hlda` | same | Bus hold, granted between unlocked cycles (refused while `lock_n` is low) |

The SX drives A23–A1, so physical addresses wrap at 16 MB.

## 3. Functional description

### 3.1 Structure

- **Fetch.** Instruction bytes are fetched one per transaction from CS:EIP into a 16-byte window until the decoder's length is satisfied. A byte beyond the CS limit is marked invalid and raises #GP(0) only if the instruction uses it. A byte whose page translation faults is marked the same way and raises #PF (CR2 = its linear address) only if needed.
- **Decode.** `intel_80386_decode` is combinational. It parses prefixes, the opcode, ModR/M, SIB, displacement and immediates (PRM 17.2). The core evaluates the effective address with the register values at the start of the instruction.
- **Execute.** A micro-sequenced state machine. Every data access runs S_CHK (segment checks and base), S_XLATE/S_WALK (TLB lookup and page walk) and S_MEM (one or two physical requests). Register state is committed after the last access that can fault, except where measured 386 behaviour commits earlier (POPA; see 3.3).
- **Subroutine states.** S_DESC reads a descriptor; S_SEG loads DS/ES/FS/GS/SS in protected mode; S_FAR performs far JMP/CALL (code segments and call gates, with the inner-level stack switch and parameter copy), RETF, IRET and the return to V86 mode; S_IOCHK checks the I/O permission bitmap; S_FAULT applies the double-fault rule; S_INT delivers interrupts and exceptions through the IVT (real mode) or the IDT.
- **Boundary.** S_BOUND starts each instruction: NMI, then INTR (IF = 1), are taken unless the previous instruction was MOV SS, POP SS or an STI that set IF.
- **Divide.** `intel_80386_divider` is an iterative 64/32 restoring divider (64 cycles). The core applies the size-specific overflow rules.

### 3.1a Protected mode, paging and V86 behaviour (PRM chapters 5–10, 15)

| Area | Behaviour |
| --- | --- |
| Segment checks | Null selector, data write to code or read-only data, read of execute-only code, limit, and expand-down data (valid above the limit up to FFFFh or FFFFFFFFh by D/B); #SS for SS, #GP otherwise. Read-modify-write operands are checked for write |
| Segment loads | SS: RPL = DPL = CPL, writable data, else #GP(sel); not present #SS(sel). DS/ES/FS/GS: data or readable code, DPL ≥ max(CPL, RPL) unless conforming code; not present #NP(sel). Null selectors load an invalid cache. The accessed bit is written to the descriptor's byte 5 |
| Far transfers | Code segments: conforming DPL ≤ CPL, nonconforming RPL ≤ CPL and DPL = CPL. Call gates: gate DPL ≥ CPL and RPL; CALL to a more privileged nonconforming segment switches to SS:ESP of that level from the TSS (386 or 286 format) and copies the gate's parameter count |
| Returns | RETF/IRET: RPL ≥ CPL. An outer return pops ESP and SS, and nulls ES/DS/FS/GS whose DPL is below the new CPL (data and nonconforming code). IRET from CPL 0 with VM set in the image returns to V86 mode |
| Flags | POPF/IRET change IOPL only at CPL 0 and IF only when CPL ≤ IOPL. POPF never changes VM and clears RF. V86 POPF/PUSHF/IRET/INT n/CLI/STI raise #GP(0) when IOPL < 3 |
| I/O | IN/OUT/INS/OUTS with CPL > IOPL, or in V86 mode, check the bitmap of a 386 TSS (#GP(0) if any bit is set or the bytes lie beyond the TSS limit) |
| IDT delivery | Gate type, software-INT DPL check, presence, target code segment and stack switch as for call gates; from V86 the target must be DPL 0 and GS FS DS ES are pushed and nulled. TF NT VM RF are cleared; IF is cleared by interrupt gates. Error codes carry EXT for external events and exceptions |
| Paging | PDE at CR3 + 4×lin[31:22], PTE at PDE.base + 4×lin[21:12]. Not present, or a user access to a supervisor page, or a user write to a read-only page, raises #PF with CR2 = linear address and error code {U/S, W/R, P}. Accessed bits (and the dirty bit on writes) are set after the checks pass. TLB: 32 entries, direct mapped on lin[16:12]; flushed by writes to CR0 and CR3 |

### 3.2 Real-mode segment model

A segment register load in real mode changes only the selector and the base (selector×16). The cached limit and attributes are kept (PRM chapter 14), so limits loaded by the harness or by a future LOADALL persist. Data accesses check `offset + size − 1 ≤ limit` without wrap-around. A word at offset FFFFh in a 64K segment therefore faults.

### 3.3 Behaviour measured on the reference captures

These behaviours are not stated, or are stated as undefined, in the PRM. Each was measured on the pinned 386EX captures and is implemented as measured.

| Behaviour | Evidence |
| --- | --- |
| A SIB byte with index 100b (none) and a nonzero scale scales the **base** register | 67-prefixed files, e.g. 6700 #20 (`67 00 9C E0 …`): the captured address equals DS.base + EAX×8 − 183Bh; also the upstream README |
| SHLD/SHRD r/m16 with count > 16: the source refills itself; result = top/bottom 16 bits of dest:src:src (SHLD) or src:src:dest (SHRD) | 0FA4/0FA5/0FAC/0FAD: about 1,000 records per file |
| Shift/rotate OF whenever the masked count ≠ 0: MSB(res)⊕CF for ROL/RCL/SHL/SAL; MSB(res)⊕MSB−1(res) for ROR/RCR/SHR/SAR. This includes RCL/RCR whose effective count (mod 9 or 17) is 0 | D2.x and D3.x register forms: every record |
| Byte SHL/SHR by 16 or 24 sets CF as a shift by 8 would (other counts > 8 give CF = 0) | D2.4, D2.5 |
| POPA writes each register as it is popped. A stack fault part-way leaves the earlier registers loaded, and ESP unchanged | 61 #681 |
| POPAD on a 16-bit stack loads ESP[31:16] from the skipped ESP slot | 66 61 (2,207 of 2,500 records fail otherwise) |
| PUSHA/PUSHAD write the frame from its lowest address upwards (DI first) | 66 60 #302, #704 (faulting frames) |
| PUSHFD pushes EFLAGS with VM, RF and bits 15, 18–31 clear | 66 9C |
| A 32-bit POP Sreg reads only the selector word (and checks only its 2-byte limit) but releases 4 bytes | 66 07/17/1F, 66 0F A1/A9 at SP = FFFEh |
| The interrupt vector is read **before** the frame is pushed | 62 #1752, F6.6 #1403, F7.6 #701 (frame overlapping the IVT entry) |
| DAS: CF from the low-nibble step is kept when the high adjust is not taken | 2F |
| An invalid LOCK prefix raises #UD in preference to the 15-byte length #GP | 16- and 17-byte LOCK forms in 67 66 69, 67 66 81.7, 67 66 C7 |
| LOCK is valid with opcode 82h (alias of 80h) | 82.x |
| MOV r32, Sreg zero-extends the selector | 66 8C register forms (253 records) |
| D1. IDIV r/m8 divides the dividend magnitude in eight shift-and-subtract steps whose partial remainder keeps only 8 bits (the bit shifted out is lost). #DE is raised when the dividend is 8000h or the 8-bit step quotient exceeds 7Fh (80h for a negative result); otherwise AL = ±quotient and AH = remainder with the dividend's sign. When the true quotient fits, this equals true division; when it does not, a step quotient of 80h can complete without #DE (AL = 80h) | F6.7 and 67 F6.7: all 173 records whose true quotient is out of range, 9 of them without #DE (e.g. F6.7 #469: AX = 648Ch, divisor B7h → AX = 0C80h); the same model also predicts all 173 IDIV r/m16 overflow records (all fault). The 16- and 32-bit forms keep true division: no capture separates the two there |
| D2. AAM 0 sets SF, ZF and PF from AL >> 1 (as a byte) and clears OF, AF and CF before raising #DE | D4: all 12 `aam 0` records (PF = parity of AL[7:1]; SF = 0; ZF = 0, no sampled AL is 0 or 1) |

### 3.4 Assumption ledger

These are behaviours that the PRM does not state and that the captures do not settle. Each has an `ASSUMPTION:` tag in the RTL.

| Id | Assumption | Validation status |
| --- | --- | --- |
| A1 | The core fetches instruction bytes one per transaction; the chip tops' prefetch queue (Q1–Q4) answers them from code doublewords read ahead | The queue changes bus order and timing only; the pin-level lockstep runs (DX, SX) with the queue match the trace oracle |
| A2 | Clock counts differ from the original microcode | Out of the M1 contract |
| A3 | Logical operations clear AF | Captures mask AF for these opcodes (f_umask); not validated |
| A4 | A 32-bit PUSH Sreg decrements ESP by 4 and writes only the 16-bit selector; the upper word of the slot is unchanged | The physical captures cannot distinguish the two; the Bochs trace oracle writes 16 bits (CWSDPMI pushes DS with a nonzero upper stack word) |
| A6 | Reset state: CS=F000h, base FFFF0000h, EIP=FFF0h, EFLAGS=2, CR0.ET = `cp_present_i` (PRM 10.1), other CR0 bits 0, DX=0303h | Checked by `tb/tb_review.cpp` (both `cp_present_i = 0` and `1`); not validated against a physical reset trace |
| A7 | MOV r32, Sreg zero-extends | Validated by 253 capture records (3.3) |
| A8 | ESC (D8–DF) with EM = TS = 0 and no coprocessor completes as a no-op | No captures for D8–DF; must be checked against a physical no-387 trace |
| A9 | 16-bit SGDT/SIDT store the high base byte as zero | No captures for 0F01; unvalidated |
| A10 | LOCK with a register destination raises #UD | Validated by the pinned captures (`0FA3`, `0FBA.4`, `0FAB`: 12–14 register-form records per file all end in #UD) |
| A11 | Task switch details the PRM leaves open follow the trace oracle: a 286 TSS loads the upper halves of the general registers as FFFFh and zero-extends FLAGS into EFLAGS; null selectors in the new task only clear the cache valid bit; the outgoing EFLAGS image has NT cleared for IRET | CWSDPMI (386 TSS), PMPATHS (286 TSS) and `tb/tb_review.cpp` (CALL/NMI task gate + IRET with NT=1, 286 TSS EFLAGS[31:16] zero-extension, TSS-in-LDT #GP) |
| A12 | The TLB is 32 entries, direct mapped (the 386's is 32 entries, 4-way). Software that changes a page-table entry without flushing can observe a different stale translation. `MOV r32, TR6/TR7` (0F 24) and `MOV TR6/TR7, r32` (0F 26) are implemented as CPL-0 register storage only; TLB test lookup/write commands are not modelled | The traced software flushes through CR3; TR6/TR7 register moves checked by `tb/tb_review.cpp` |
| A13 | Interrupt shadow: MOV SS and POP SS inhibit INTR and NMI for one instruction; STI only when it sets IF | Matches the Bochs trace oracle over every traced interrupt |
| A14 | RF is set in the EFLAGS image pushed for fault-class exceptions (0, 5–7, 10–14, 16) and when a REP string is interrupted between iterations (not for a TF single-step trap alone); it is cleared by every delivery and when the next instruction starts | PRM 12.3.1.1; matches the trace oracle and `tb/tb_review.cpp` |
| A16 | Retired: the coprocessor now runs concurrently (2.5) | — |
| A19 | The 386, not the 387, keeps the instruction and data pointers and the last opcode, and writes them into FSTENV/FSAVE images. The opcode word carries the operand size and mode to the 387 (P1) | The 80386 errata on FSTENV opcodes and the os2museum note "Minor 387 Documentation Mystery" place the pointers in the 386. The image layout is checked by FPUTEST (16-bit real) and FPUENV (all four formats, with FLDENV round trips) against the trace oracle. The opcode-word encoding is not documented |
| A20 | #MF priority: #NM, then BUSY# wait and #MF, then the operand's segment and page faults. The control forms listed in 2.5 skip the ERROR# test | Follows the Bochs FPU instruction prologue. MFTEST (FWAIT, FLD1, a prefixed FADD; FNSTSW, FNSTCW, FNSTENV, FNCLEX, FNINIT not faulting) matches Bochs at CPU level 4 with CR0.NE = 1 |
| A17 | LOADALL is a CPL-0 instruction (#GP(0) at CPL > 0, #UD in V86 mode); after it, CPL is the DPL of the loaded SS cache in protected mode and 0 in real mode; the cache valid bit is the loaded P bit | Table layout from the ArduinoX86 firmware (revision e3eff752) that loads physical 386EX state; directed bench `tb/tb_loadall.cpp`; no oracle implements the instruction |
| A18 | Debug-register matching follows the Bochs rule: B bits are reported for every breakpoint whose type and range match, the trap only for enabled ones; DR7 LE/GE are ignored (exact matching); an instruction breakpoint fault does not set RF in the pushed image | DRTEST (real mode), PMDBG (32-bit protected mode: RF set by the handler in a 32-bit frame, write trap, single step, the TSS T bit), V86DBG (the same at CPL 3 and in V86 mode, with #GP for MOV DR and INT 3 through DPL-3 gates) and DEBUG.COM single-stepping match the trace oracle |
| A21 | Shutdown: a fault during #DF delivery runs one shutdown special cycle (byte address 0: BE3#-BE0# = 1110 on the DX, A1 = 0 with BLE# on the SX, M/IO# = 1, D/C# = 0, W/R# = 1), then the core waits in shutdown until an unmasked NMI or RESET (HRM 3.1.8) | Datasheet 231630 table 5-2 and HRM 3.1.8. Checked by `tb/tb_loadall.cpp` (core port) and `tb/tb_review.cpp` (DX pins: BE0# shutdown cycle and NMI wake-up) |
| A22 | On the 386 SX, coprocessor cycles (I/O at 800000F8h-800000FFh) drive A23 high, so the 80387SX sees them at 8000F8h-8000FFh (NPS2 = A23); other I/O cycles drive A23 from address bit 23 | Intel386 SX coprocessor interface; checked by the SX pin-level runs with the 80387SX profile decoding the pins (`design/intel_80387/intel_80387sx`) |
| A23 | WAIT and ESC waits on BUSY# are interruptible by an enabled INTR or unmasked NMI, leaving EIP at the WAIT/ESC instruction. Once the opcode has been written to the coprocessor, waits for PEREQ are not: the coprocessor may already have popped its stack and keeps BUSY# low until the operand is transferred. If BUSY# has been active and goes inactive without PEREQ, the instruction has no operand to store and ends | 8086-family WAIT semantics and PC/AT IRQ 13 BUSY#-latch recovery; checked by `tb/tb_review.cpp` (not directly stated in the 1986 386 PRM). The PEREQ part follows from Quake 1.06, which stopped at an FSTP while it was interruptible ([failure note](../../../../failure_notes/2026-12-22-i386-x87-store-interrupt-deadlock.md)); checked by `tb/directed.s` of the [Am5x86](../../../amd_am5x86/amd_am5x86/README.md) |
| A25 | An update of an Accessed or Busy bit reads the access byte again with LOCK# and changes only that bit. P and the type are not checked again. If S has changed, the byte just read is written back | HRM 3.5.1 requires the lock but does not describe a second check |
| A15 | Hidden segment caches: a null selector load (MOV/POP/LxS) sets base 0, limit 0, attribute 10h; leaving V86 mode clears only the valid bit; clearing CR0.PE makes the CS cache a present read/write data segment | Not architecturally visible; matches the trace oracle's representation, which the bench compares field by field |

### 3.5 Capture-fixture properties

These belong to the test fixture, not to the core.

- I/O reads return FFh, except ports 22h/23h, which read 7Fh/42h. Those ports are the 386EX's internal remap register.
- HLT is injected at the first code fetch after the instruction under test, as the capture board does.

## 4. Error handling

Faults restore EIP to the first prefix byte of the faulting instruction. An exception during the delivery of another follows PRM table 9-3: contributory after contributory, or contributory or page fault after a page fault, becomes #DF(0); any exception during #DF delivery enters shutdown (`shutdown_o`). In real mode no error code is pushed.

## 5. Timing

Functional only: no clock-for-clock equivalence and no electrical timing.
