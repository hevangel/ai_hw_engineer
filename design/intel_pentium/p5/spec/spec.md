# P5 code read contract

Initial target is Intel's original 60 MHz SX948, D1, family/model/stepping
5/1/7, 273-pin PGA, 4.75–5.25 V, 60 MHz external clock. See the
[family ledger](../../README.md) for Intel 243326-001 p. 4 and
241595-002. This slice implements only the ordinary non-pipelined code read
common to the 60/66 MHz parts. It makes no stepping-specific errata claim.

## p5_code_read

Source [Intel 241428-003](https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241428-003.pdf),
vol. 1, ch. 5 BRDY#, CACHE# and KEN#, table 6-10, table 6-12 and figs. 6-8/9.

* On a rising clk edge with req_valid and req_ready accept the aligned
  physical quadword req_addr[31:3] and internal req_cacheable. Drive T1
  for one clock with ads_n low, addr[31:3] equal to the accepted address,
  be_n[7:0] zero and cache_n inverse of eligibility. M/IO#, D/C#, W/R#
  are implicitly 1,0,0. T2 follows with ads_n high. Ignore brdy_n in T1.
* In T2 sample data_in[63:0] only on brdy_n low. With NA# inactive,
  sample ken_n on the first such transfer only. If both cache_n and ken_n
  are low complete after four transfers, otherwise after one. Waits can
  intervene anywhere. Only the starting address is strobed externally.
* Assemble accepted quadwords into line_data[255:0], bits 63:0 at the
  lowest address. Starting slots 0,1,2,3 respectively use sequences
  0123, 1032, 2301, 3210. On completion pulse done for one clock with
  line_valid high for a full fill only. For a single read only the starting
  slot is meaningful. Keep addr stable through completion.

## Assumptions and boundaries

ASSUMPTION: Internal synchronous active-low rst_n aborts a request and
clears completion. A single outstanding request, registered completion,
and an always-consuming client are local integration choices. req_ready is
high in idle, including during done, and requests during reset are ignored.
No external reset timing, address pipelining, backoff, parity, snoops,
exceptions, cache policy generation, tag installation or instruction
execution yet. Recheck the interface against real instruction streams before
CPU sign-off.

## p5_fetch

Intel 241428-003 §4.3 table 4-2 gives CS base FFFF0000h plus EIP
FFF0h after RESET. Start the physical byte cursor at FFFFFFF0h. CR0 resets
to 60000010h so line allocation starts disabled. Per §3.7.3 table 3-2,
disabling fills still permits hits. Section 3.7.1 specifies 128 sets of
two 32-byte lines with a valid bit per code line and LRU per set.
Use address bits 31:12 as tag, 11:5 as set, 4:3 as quadword and 2:0
as byte. RESET invalidates all lines.

ASSUMPTION: Physical address redirects and fill_enable writes are internal
inputs pending decode, translation and CR0 integration. Apply fill_we on a
clock edge to change policy for subsequent requests. The byte stream uses
valid/ready and advances by one on acceptance. Redirect overrides acceptance
and immediately masks stale bytes. Drain any outstanding bus transaction
without installing its result, including when redirect coincides with done.
Choose invalid way 0 first, update LRU on hits and fills, and wait for the
whole burst before delivering bytes. These are integration choices, not
claims about cycle timing. No snoops, INIT, page attributes, segment limit
checks, full reset register file or instruction decoding are modeled.

## Real-mode D1 and first scalar execution path

Intel [241430-004](https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf)
vol. 3 ch. 25, entries JMP, Jcc, MOV, XOR, CMP, CLI, IN, OUT and NOP
define encodings and effects. Vol. 1 table 4-2 and §4.3 give the reset
CS cache and the first far transfer. Start CS:IP at F000:FFF0 with hidden
base FFFF0000h, FLAGS=2 and low GPR words zero except DX=0517h (D1).
An immediate far jump reloads the base even if CS is unchanged.

Accept unprefixed EA ptr16:16, E9 rel16, EB/74/75/73 rel8, B0–BF
immediates, register-only 88/89/31, 3C imm8, E4/E6 imm8, FA and 90.
The decoder holds a complete packet while stalled. Unsupported encodings
stop at their starting PC without retiring. This is a model boundary,
not a hardware exception. XOR leaves undefined AF clear in this model.
Relative branches use the IP after the entire instruction as their base.

ASSUMPTION: Single-issue functional execution with 16-bit register state,
a serialized byte collector and ready/valid byte port I/O. No P5 cycle
timing or dual issue is inferred. The testbench supplies port responses.
No interrupts, protected mode, general prefix handling, segment
limit faults or exception delivery. The implementation covers execution
within a real-mode segment, excluding sequential segment wrap.

## Real-mode data and stack transactions

Intel 241430-004 ch. 25 (MOV, CMP, CLD/STD, REP, STOS, PUSH, POP,
CALL and RET) defines these 16-bit operations. Decode 8E register sources
for ES, SS and DS, 88–8B register or memory MOV with 16-bit ModR/M,
80 /7 register CMP, FC/FD, F3 AB, 50–5F, E8 and C3. Use DS except for
BP-based addressing (SS), stack (SS) and string destinations (ES).
Compute offsets modulo 65536 before adding the segment shifted left four.
CALL pushes the sequential IP. PUSH SP stores the pre-decrement value,
and POP SP uses the loaded value. REP STOSW updates CX and DI once per
accepted store and retires once, including a zero-trip case.

ASSUMPTION: A separate internal ready/valid data interface transfers a
byte or little-endian word at a physical byte address, including unaligned
words. Hold requests until accepted. Read data is valid on acceptance.
This precedes cache and external bus integration. Exclude segment crossings,
faults, interrupt inhibition after loading SS, A20 masking and code/data
coherence. No general prefix or protected-mode support.

For the BIOS subroutine prologues include 83 /0 register ADD with a
sign-extended byte and all six arithmetic flags, PUSH DS (1E), and
MOV between segment registers and r/m16 (8C/8E). Allow ES, SS, DS and
reading CS. Reject writes to CS and unsupported segment indices.

## Firmware formatter path

Intel 241430-004 ch. 25 entries INC, DEC, LEA, AND, XOR, TEST, Jcc,
PUSH, POP, LDS and OUT. Support 40–4F with CF preserved, LEA uses the
wrapped offset, 24 imm8, 30/84/85 register forms, all short and near
16-bit conditional jumps, FF /6 memory PUSH, 1F POP DS, C5 memory LDS,
and EE byte output to DX. PUSH memory samples the source before updating
SP. LDS reads offset then selector before publishing either register.
ASSUMPTION: split these two-access operations across two independent
ready/valid transactions, with no intervening interrupt or exception.

## Interrupt vector initialization

Intel 241430-004 ch. 25 SHL, XOR, REP, STOS, LOOP, MOV and ADD.
Retain high halves of the integer registers across 16-bit writes. Support
66 C1 /4 register shifts and 66 31 register XOR, F3 66 AB using CX and
DI, E2 LOOP, 81 /0 register ADD, A2/A3 and direct C6/C7 /0 stores.
Data writes can transfer a full dword. Shift counts are masked to five
bits. Preserve flags for count zero and compare only defined flags after
shifts. No general 32-bit address-size handling yet.

## Keyboard, clock and interrupt-controller initialization

Intel 241430-004 ch. 25 IN, MOV, SHL/SHR, ADD, AND, OR, MUL and IMUL.
EC reads a byte from the full DX port into AL on acceptance. A0/A1 use
DS with a direct 16-bit offset. Add register forms of 00, 09, 80 /4,
C0 /5, C1 /4, F6 /4 and accumulator AND 25. Operand-size override 66
supports register 01, 89, 6B, F7 /4, B8–BF and direct 89 stores.
IMUL sign-extends imm8, truncates to 32 bits and sets CF and OF when
the signed product does not fit. MUL publishes the unsigned double-width
product with CF and OF indicating a nonzero upper half. Other arithmetic
flags after multiply are undefined.

ASSUMPTION: multiply is combinational for scalar testing. The testbench
models keyboard responses and fixed BCD CMOS time, without physical
peripheral timing, and returns zero for absent serial and parallel ports.

## PCI probe and ROM signature

Intel 241430-004 ch. 25 IN/OUT, PUSH/POP, LEAVE, OR, MOV and CMP.
Add 66 50–5F with the 16-bit stack pointer, PUSH CS, LEAVE, byte OR,
word DX input, dword DX output and the comparison forms used by the
firmware (3D, 3B, 81 /7). Support C6 /0 disp8 stores. For stack
operations update SP modulo 65536, retaining high ESP except for POP ESP.
ASSUMPTION: The external I/O port interface conveys a byte count and
32-bit data. The test machine has no PCI devices and returns FFFFh
on vendor ID reads. Its optional VGA image occupies C0000h–C7FFFh.

## Option ROM checksum and dispatch

Intel 241430-004, ch. 25, PUSHA (25-256), POPA (25-250), CALL
(25-50), RET (25-271), PUSH, SHL, ADD, TEST, OR and OUT. PUSHA
stores AX,CX,DX,BX,original SP,BP,SI,DI on a descending 16-bit stack.
POPA skips the saved SP slot. FF /3 reads a 16:16 pointer before
pushing old CS and sequential IP. CB restores IP and CS. Use the new
real-mode CS base for the very next fetch. Add PUSH immediate (68/6A),
D1 /4 register SHL, 02 byte ADD, A8 TEST, 0D OR and EF word output.

ASSUMPTION: Serialize stack word transactions and commit register state
only after the final accepted transfer. PUSHA store order follows Intel
pseudocode. No stack faults, interruption or speculative rollback. A
partial store sequence may leave writes visible if reset intervenes.

## Real-mode software interrupts

Intel 241430-004 ch. 25 INT/INTO, IRET, PUSHF, SHL, INC, CMP and MOV.
CD imm8 pushes FLAGS, CS and sequential IP, clears IF and TF and loads
the offset and selector from vector*4. CF restores the three words. Model
only the low FLAGS word and the reset interrupt table base. AC, VM,
interrupt gates and exceptions are outside this checkpoint. Add 9C,
2E 8A memory loads, 38 register CMP, FE /0 register INC and D3 /4
register shifts. No asynchronous interrupt delivery is implied.

## VGA palette and text memory

Intel 241430-004 ch. 25 TEST F6/F7 /0 reads a byte or word, ANDs
it with the immediate for flags and never writes the operand. CF and
OF clear, AF is undefined. Include ADD 01 register and 05 AX, OR 0C,
AND 81 /4 register, CMP 3A, byte DEC FE /1, word SHR C1/D1/D3 /5,
ES push/pop and LODSB. LODSB reads DS:SI into AL, then advances or
decrements SI according to DF on successful transfer. ModR/M immediate
loads follow the displacement. Mask shift counts to five bits. Preserve
CF on INC and DEC. No additional device timing is inferred.

For cursor setup, implement Intel 241430-004 ch. 25 IMUL F7 /5
(register source). Write the full signed AX times r16 product to DX:AX.
Set OF and CF if the result cannot be sign extended from AX. SF, ZF,
AF and PF are undefined. Include SHL C0 /4 on byte registers with a
masked immediate count. Zero count preserves flags and destination.

## Font transfer

Intel 241430-004 ch. 25 specifies SUB AL/AX,imm (2C/2D), ADD
r16,r/m16 (03), near indirect JMP through CS memory (2E FF /4)
and REP MOVSB (F3 A4). For each iteration, read DS:SI then write
ES:DI, adjust both offsets by +1 or -1 according to DF and decrement
CX. With zero count, perform no data transfer. Preserve arithmetic
flags on the jump and string copy. Fault restart remains open.

## Option ROM return and text output

Implement real-mode POPF (9D) with the same writable low flags as
IRET and SP increment by two. NOT F7 /2 register preserves flags.
REPNE SCASB (F2 AE) compares AL minus ES:[DI] with SUB flags. Advance
DI by one according to DF, decrement CX, and stop on equality or count
exhaustion. Zero count leaves flags and DI unchanged. Support ADC
80 /2 registers with carry input, OR 0A r8,r/m8 and D0 /5 SHR r8,1.
See Intel 241430-004 ch. 25, especially pp. 25-252 and 25-283.

## System firmware disk probe and timer wait

Intel 241430-004 ch. 25 governs CMP 39, JCXZ E3, LES C4, REP STOSB,
STC, STI, XOR 32 and OR 80 /1. Read the LES offset and segment before
committing either. Use ES:DI for byte stores and update DI by one per
completed write. JCXZ preserves CX. For memory OR, hold the operand
across the stalled read/write pair and update flags on the write.
STI sets IF. Interrupt inhibition and external IRQ delivery remain open.

Include CMP EAX,imm32 (66 3D) and register CMP r16,imm8 (83 /7),
sign extending the byte before subtraction. Preserve the destination.

## Real-mode HLT and maskable wakeup

Intel 241430-004 ch. 25 HLT, STI, INT and IRET. Retire HLT once,
saving the following instruction address. Remain halted until reset
or an enabled interrupt. When IF is set, latch the supplied vector
on acknowledgment, push FLAGS, CS and the post-HLT IP, clear IF and
TF, and load the real-mode vector. No instruction retires for entry.
ASSUMPTION: the platform provides a vector with its interrupt request
and accepts a one-clock acknowledge. This checkpoint handles halted
boundaries only. Running interrupt sampling, NMI, bus acknowledge
cycles, power management and interrupt inhibition remain open.
Implement 66 A1/A3 dword transfers at DS:moffs16 and 66 40-47 dword
INC with CF preserved and OF/SF/ZF/AF/PF updated.

## BIOS tick arithmetic

Intel 241430-004 ch. 25. Include 66 25 AND EAX,imm32, 66 09 OR
r32,r32 and 0B OR r16,r/m16. Implement SS override for memory SUB
2B, SBB 1B and 66 3B CMP, with 16-bit addressing. SBB includes
incoming CF in the subtraction, including nibble and full borrows.

## ATA boot-sector transfer

Intel 241430-004 ch. 25 INS and REP require one word from DX per
completed ES:DI store for F3 6D. Honor DF, no access for zero count,
and decrement CX only after the write. ASSUMPTION: separately stalled
logical I/O and memory interfaces, with one buffered input word.
No fault or interrupt restart within REP yet.

Add SS overrides for OR r16,m16 and INC m32, CWD, TEST r32,r32,
SUB 28 register, 81 /5 register and 2B, 23 AND, single-bit RCL/RCR
and unsigned DIV register word. Stop on divide faults until #DE
delivery exists. INC preserves carry. Rotate changes only OF and CF.

## MBR relocation

Add 33 XOR r16,r/m16, 80 /7 CMP byte memory, and repeated MOVSW.
Accept F2 A5 as an unconditional count-controlled copy for compatibility
with the DOS MBR and Unicorn. ASSUMPTION: like F3 A5, the F2 encoding
ignores ZF here. Intel 241430-004 ch. 25 defines REP MOVS with F3.

## DOS volume bootstrap

Follow Intel 241430-004 ch. 25 for PUSH SS, SS-overridden LDS, ES
byte MOV load and immediate CMP, STOSB without REP, C7 immediate
stores, CBW, MUL/DIV word memory, ADD 01 and SUB 28 memory, SUB 2A,
CMP 38, SHL D2 /4, XCHG register bytes and REPE CMPSB. Read the
destination and source for CMPSB, set flags from DS:SI minus ES:DI,
and adjust both indices according to DF. Stop on mismatch or exhausted
CX, with no reads or flag changes at zero count. ASSUMPTION: stall
read-modify-write operations between accesses and commit flags on
the completed write. Memory divide errors stop before retirement.

## IBMBIO relocation

Implement SUB 29 and INC FF /0 word memory using the stalled read and
write sequence. INC preserves CF. See Intel 241430-004 ch. 25. Fetch
the relocated loader and then the new bytes at the original entry.

## Resident DOS interrupt setup

Follow Intel 241430-004 ch. 25 for CS-relative MOV stores and INC r/m8,
AND r/m8,imm8, ROL r8,1, STOSW and XCHG AX,r16. Preserve CF on INC
and update only CF and OF on a one-bit rotate. Address STOSW via ES:DI.

Support CS-prefixed CMP byte memory with an immediate and ES-prefixed
CMP r16,m16 through the existing subtraction flag paths.

DIV r8 shares the unsigned divider. Divide AX by the selected byte,
return AH remainder and AL quotient, and use the existing fault stop
when AH is at least the divisor, including zero.

## Clock and date setup

Implement RCR r8,1 with the old carry entering bit 7, bit 0 entering
CF and the new top two bits defining OF. CLC clears only CF. Support
CS-relative MOV r/m8,imm8 and MOV r/m16,imm16 with memory operands
(Intel 241430-004 ch. 25). The latter needs up to seven instruction bytes.

## DOS day count and disk handler entry

Follow Intel 241430-004 ch. 25 for CS overrides on ADD r/m16,r16,
INC r/m16 and MOV r16,r/m16. Preserve carry for INC. Unprefixed MOVSB
and MOVSW transfer one element even when CX is zero and preserve CX.

CS overrides also apply to MOV m16,Sreg and the pointer read for
CALL m16:16. The return frame still uses SS:SP.

Support CS-relative PUSH and POP m16, MOV AX,moffs16 and MOV Sreg,m16
for ES, DS and SS. RETF imm16 reads the saved IP and CS and advances
SP by four plus the immediate modulo 65536 (Intel 241430-004 ch. 25).

## DOS disk tables and partition scan

Implement OR r16,imm16, OR r/m16,r16 and XOR r8,imm8. Clear CF
and OF and derive SF, ZF and PF from the result. Support ES-relative
CMP m16,imm16 and MOV r16,m16 (Intel 241430-004 ch. 25).

For partition bounds implement SBB r16,imm8, ES ADD/ADC r16,m16,
CMP m16,imm8 and ROR r8,1. Sign extend the imm8 and include incoming
carry or borrow in the result and auxiliary carry (Intel 241430-004).

Implement OR m8,r8 using the paired byte path and ADC r16,imm8
using the word adder with sign extension and carry input.

## Resident drive list

Implement CS-relative LES, ES-relative CMP m8,r8 and MOV m16,r16,
INC/DEC byte memory, ADD m16,imm16 and unprefixed CMPSB. LES publishes
both destination registers after the second read. CMPSB advances SI
and DI once and leaves CX alone. INC/DEC retain CF (Intel 241430-004).

Support LODSW with direction-sensitive SI, CS MOV m8,r8 and CS OR
r8,m8. Use the original source register even for high-byte encodings.

## Kernel loading

Implement CS-relative CMP m16,imm16 and SUB m16,r16, and ES-relative
MUL m16 using Intel 241430-004 ch. 25. The multiplier produces DX:AX
and sets CF and OF iff DX is nonzero. SUB must complete its memory
write before publishing flags.

Handle ES MOV AX,moffs16, CS LDS, SS indirect far CALL and SS word
stores from a general or segment register during kernel startup.
Use the old SS for both pointer reads and return-frame writes.

## DOS driver initialization

Use Intel 241430-004 ch. 25 semantics for SS-relative immediate and AX
stores, SS byte loads, ES byte and segment stores, CS CMP r8,m8 and
near indirect JMP m16. JMP reads the destination from the effective
address without touching the stack. MOV and JMP preserve flags.

For drive parameter construction support SS ADD m8,r8 and CMP r16,m16,
ES SUB r16,m16 and immediate MOV stores, and NEG r16. NEG is zero
minus its operand and sets CF iff the original operand was nonzero.

Per Intel 241430-004 chapter 25, SUB r16,imm8 sign extends the
immediate before subtraction and updates all six arithmetic flags.
MOV ES:moffs16,AX writes a word at the specified ES offset and
preserves AX and flags.

Use Intel 241430-004 chapter 25 for CS/ES TEST m8,imm8 and m16,imm16.
Leave memory alone, clear OF and CF and set SF, ZF and PF from the
masked value. AF is undefined. ES-overridden LES and LDS fetch both
words using the old ES before committing the offset and segment.

INC word ptr ES:[effective address] uses the word read from ES,
preserves CF and updates OF, SF, ZF, AF and PF (Intel 241430-004).

IBMBIO drive setup uses SS overrides for LES, accumulator MOV at
direct byte and word offsets, and INC m8. Per Intel 241430-004
chapter 25, LES commits ES and the offset together, MOV AL preserves
AH and INC preserves CF while updating OF, SF, ZF, AF and PF.

For real-mode 9A ptr16:16, push CS then the sequential IP on SS:SP,
decrementing SP by two per word. Load the immediate segment and
offset, preserving flags (Intel 241430-004 chapter 25, CALL).

Per Intel 241430-004 chapter 25, XCHG r/m16,r16 preserves flags and
implicitly locks memory forms. On the scalar data interface mem_lock
covers both transfers, including wait cycles. System arbitration and
physical LOCK# signaling remain outside this interface. SS CALL m16
reads the target before pushing sequential IP and preserves CS. CS
DEC m8 updates the INC flag set while preserving CF.

DOS allocation uses SS CMP m8,imm8 and CMP m16,imm8 (sign extended),
SS MOV Sreg,m16 excluding CS, and OR/AND m16,imm16. Apply Intel
241430-004 chapter 25 flag rules. Logical writes clear CF and OF
and leave AF undefined. MOV preserves flags.

Use Intel 241430-004 chapter 25 TEST m8,imm8 and CMP r8,m8
semantics with SS overrides during DOS default drive selection.

For DOS file lookup, support SS MOV m8,r8 and r16,m16, ES CMP
m16,imm8 with sign extension, CMC and CS JMP m16:16. Per Intel
241430-004 chapter 25, CMC toggles only CF. The far jump reads
offset then segment from the original CS and leaves SP unchanged.

SS and ES XCHG m8,r8 use the same implicit lock as word XCHG.
Only the selected byte lane of the register changes and flags are
preserved (Intel 241430-004 chapter 25).

For the DOS disk buffer path implement AND r/m8,r8, ES CMP m16,r16
and DS LDS/LES m16:16 per Intel 241430-004 chapter 25. AND clears
CF and OF, updates SF, ZF and PF and leaves AF undefined. CMP subtracts
the register from memory without writeback. The explicit DS override
applies to both pointer reads, even with BP addressing.

TEST AX,imm16 sets SF, ZF and PF from the masked word, clears OF
and CF and leaves AX unchanged. PUSH ES:[m16] reads through ES
before decrementing SP and writing through SS (Intel 241430-004 ch. 25).

For DOS pathname parsing, ES TEST m16,r16 sets SF, ZF and PF from
the masked word, clears OF and CF, and writes neither operand.
PUSH SS:m16 and POP m16 preserve flags and use 16-bit stack offsets.
CS XLAT loads AL using the original BX plus unsigned AL, wrapping
the offset at 16 bits (Intel 241430-004 chapter 25).

LAHF copies SF, ZF, AF, PF and CF into AH with bit 1 set and
bits 3 and 5 clear. SAHF restores only these five flags. Near CALL
r16 pushes sequential IP and branches to the pre-push value of the
register, including SP (Intel 241430-004 chapter 25).

CMPSW subtracts ES:DI from DS:SI and advances both indices by two
according to DF. REPE CMPSW consumes one CX per completed pair and
stops at the first mismatch or CX zero. An initially empty repeat
preserves flags and indices (Intel 241430-004 chapter 25).

SS OR, AND and XOR m8,imm8 update one byte in the stack segment.
Clear CF and OF and derive SF, ZF and PF from the result. AF is
undefined (Intel 241430-004 chapter 25).

ROL r16,CL masks CL to five bits. Zero preserves flags, otherwise CF
receives bit zero of the rotated word and OF for count one is MSB XOR CF.
NOT r8 preserves flags. AND r8,r/m8 uses the logical flags above.

SBB r16,r/m16 subtracts the source and incoming borrow. ES overrides
select the extra segment for AND r8,m8, OR m8,imm8, ADD m16,r16,
ADC m16,imm8 and DIV m16. Sign extend the ADC immediate. DIV consumes
DX:AX and returns quotient in AX and remainder in DX. Preserve the
existing unsupported stop on divide error after one accepted read.

XCHG ES:m16,r16 exchanges the selected word and register without
changing flags. Assert the implicit lock for both data transfers.

DEC m16 (FF /1) reads and writes one word at the same effective address.
Use DS or SS according to the addressing mode, or the explicit CS or ES
override. Subtract one modulo 65536, update OF, SF, ZF, AF and PF and
preserve CF (Intel 241430-004 chapter 25).

CS CMP r16,m16 compares the register against a word at CS base plus
the 16-bit effective offset. SS ADD m16,r16 and SS INC/DEC m16 use
SS even for non-BP addressing. INC/DEC preserve carry. ADD writes
all six arithmetic flags (Intel 241430-004 chapter 25).

XCHG r/m8,r8 uses the default address segment for memory operands
and asserts lock across both transfers. Flags are unchanged.

The shell loader uses ADD AL,imm8, ADC r16,r/m16, SHL r8,1,
MOV m8,imm8, SS CMP m8,r8, ES CMP r8,m8, ES OR m16,imm16,
ES POP m16 and ES MOV moffs8,AL. Apply the segment override only
to the memory operand. POP reads SS:SP first and advances SP by two.

For shell and batch processing support ES ADD m16,imm8, byte ADD/SUB
register immediates, indirect far JMP m16:16, LOOPNE, DS MOV r16,m16,
SS TEST m16,imm16, ES MOV Sreg,m16, ES INC/DEC m8 and SCASB.
SCASB without REP performs one comparison and leaves CX unchanged.
LOOPNE decrements CX then branches only if CX is nonzero and ZF clear.

The real-mode startup subset includes ADC r/m16,r16 and SBB AX,imm16.
SMSW r16 returns CR0[15:0] (0010h at reset). FNINIT initializes x87
control to 037Fh and status to zero. FLDCW loads the control word and
FNSTCW and FNSTSW store control and status as words. Only initialization
and environment probes are in scope here. Arithmetic and exceptions
remain open (Intel 241430-004 instruction descriptions).

Intel 241430-004 pp. 25-73–74 specifies CPUID leaf 0 with max leaf 1
and GenuineIntel, leaf 1 with signature 0517h for the selected stepping,
zero EBX and ECX, EDX=01BFh. These are the chip target's feature bits.
The RTL still implements a subset. The real-mode detection path supports
PUSHFD/POPFD with ID and AC, MOV and XOR r32,r32, BTC r32,imm8 and
SHR r32,imm8. The real-mode stack address size remains 16 bits.

The extender builds its protected-mode tables in real mode using
AND r16,imm8 (sign extended), ENTER imm16,0, MOVZX r32,r16,
ADD r32,r32, SMSW m16, near CALL m16 and FS/GS transfers. ENTER saves
BP before allocating the local frame. Near CALL reads the target before
pushing the return offset. FS and GS reset to zero.

## First protected-mode transfer

Support direct disp16 LGDT and LIDT (both operand sizes), register
LMSW and the first immediate far jump. Store the pseudo-descriptor
limit then base, masking the high base byte for operand size 16.
LMSW updates CR0 bits 3:0 and cannot clear PE. Until a far transfer
the cached CS base remains unchanged. Accept a non-null ring-zero GDT
selector for present, accessed, nonconforming 16-bit code with 64 KiB
limit. Stop on unsupported selectors or descriptors without committing
CS or IP. Leave interrupts, paging and further segment loads out of
this first transition. See Intel 241430-004 LGDT, LIDT, LMSW and JMP.

Extend ring-zero execution to MOV SS/DS/ES from registers with present
accessed writable 64 KiB data segments, null FS/GS from memory, and LLDT
from a register with a present GDT LDT descriptor. Retain hidden bases
across PE entry and use them for stack and data accesses. Unsupported
descriptors stop before retirement. See Intel 241430-004 MOV and LLDT.

For INT imm8 at CPL0, support a present 32-bit interrupt gate targeting
a ring-zero code segment with 16-bit offset and a loaded 16-bit stack.
Validate IDT bounds, gate and target code descriptor before writing the
three dwords. Clear IF, TF and NT on entry. Support PUSHAD on this stack.
See Intel 241430-004 INT and PUSHA/PUSHAD.

Support successful LAR r32,r16 on ring-zero GDT code and data descriptors,
BT r32,imm8, and MOV r16,[r32+disp8] without SIB within the current
64 KiB segment. Stop on unsupported selectors or addressing forms.
Extend non-SIB disp8 addressing to AND r32,m32, AND m8,imm8 and MOVZX r32,m16.

Allow a shorter byte-granular DS limit on ring-zero writable segments.
Check the complete effective offset range before issuing DS transfers.

Support protected POP DS/ES for writable ring-zero descriptors, including
short ES byte reads, MOV word stores with 32-bit disp8 addressing, POPAD
and same-CPL IRETD on a 16-bit stack. Keep register updates atomic, skip
the saved ESP slot, and validate return CS and descriptor before commit.
Reject task and VM86 returns. See Intel 241430-004 POP, POPA and IRET.
Allow INC/DEC and byte and word MOV stores through protected DS with the same data limit checks as loads.

Support IMUL r16,r16,imm8 with signed truncation and CF/OF on overflow
(Intel 241430-004 IMUL). Permit ring-zero vector setup using DS moffs,
LODS, ES STOS, immediate stores, register ALU and branches, CLI and OUT.
Check full data ranges for the new memory forms. Load FS and GS from
present accessed ring-zero 64 KiB data descriptors and retain their bases.

Support MOV r32,CR0 and MOV CR0,r32 for PE transitions with the other
bits unchanged and paging off. Preserve cached segment bases until
the explicit real-mode segment loads. Support BTR r32,imm8, including
the masked index and CF result (Intel 241430-004 MOV, BTR).

Implement CLTS and allow WAIT in the initialized x87 subset without
pending exceptions. Treat legacy FNSETPM as a no-op on P5. Preserve
the x87 control word across it (Intel 241430-004, CLTS and WAIT).

Allow protected DS moffs stores and ES-relative MOV stores, PUSH SS and
REP MOVSB/MOVSW on 16-bit data segments. Validate both ends of each
element before its source transfer. Support 16-bit RET imm16 stack
cleanup per Intel 241430-004 RET.
FF /4 near register jumps redirect within CS without a memory read or stack change.
Use a staged memory selector and descriptor fetch for protected MOV DS/ES,m16 with ring-zero writable data descriptors.

For 16-bit protected RETF and RETF imm16 at CPL0, read IP and CS
from the current word stack. Validate a same-level nonconforming code
descriptor using the protected JMP checks. Publish SP, CS, cached base
and IP together. Stop for a crossing stack frame or unsupported selector.
See Intel 241430-004 RET.

Support protected JMP m16:16 through a checked 16-bit effective address.
Read both pointer words before reading the code descriptor. Permit
16-bit frame allocation, argument pushes and pops at CPL0.

Implement MOV r32 and MOVZX r32 from SS:[BP+disp8], and SHL/SHR
on dword registers at CPL0. Accept an accessed writable flat ES
descriptor with a 4 GiB limit. Support word loads using ES with
unscaled 32-bit base and index, and a single address-size 32 MOVSD
from SS to ES. Check the entire operand against the cached limit
before access. Follow Intel 241430-004 MOV, MOVZX and MOVS.

Protected LES/LDS m16:16 reads both words, checks the GDT and sets
the accessed bit on a present ring-zero writable descriptor before
publishing the register and segment. See Intel 241430-004 LDS/LES.
Accept ES-relative word ADD and ADC to memory at CPL0.

For ROR r16,imm8, mask the count to five bits then rotate through
the low four count bits. Preserve flags for a masked count of zero.
Otherwise CF receives result bit 15. For a count of one OF is the
XOR of the two highest result bits. See Intel 241430-004 ROR.
Allow protected word exchanges through checked DS, SS and ES operands.

Support immediate SHL of a real-mode memory word and SAR of a register
word. Use the final instruction byte for the five-bit count. Preserve
flags for zero counts and sign-extend SAR. See Intel 241430-004 SAL,
SAR, SHL and SHR.

For 16-bit protected operands, ADD r/m16,imm8 and SUB r16,imm8
sign-extend the immediate. DEC m16 preserves CF. Memory updates check
both bytes against the DS or SS bound before the first read. Retire
only after write acceptance. LEA r16,m computes the wrapped 16-bit
offset, preserves flags and performs no operand transfer. Reject a
register source for LEA. See Intel 241430-004 chapter 25.

Permit protected ES-relative MOV word loads, immediate byte and word
stores (26 C6 /0 and 26 C7 /0), immediate byte comparisons and REP
STOSB/STOSW. An immediate store issues exactly one write after checking
its last byte against the full cached ES bound. Check each destination element against the cached
ES limit before issue. A zero count must perform no memory accesses.

With CPL and selector RPL both zero, DS and ES loads accept present,
writable expand-up data segments at any DPL. SS requires DPL zero.
Other selector and descriptor restrictions still apply. POP and MOV segment
loads must set the accessed bit using the same checked high-dword
writeback as LES/LDS. Commit the selector and POP stack advance only
after the write succeeds. See Intel 241430-004 segment descriptors.
MOV ES,r16 accepts the same reduced writable segment limits as POP ES.

For same-CPL INT through a 32-bit interrupt gate, use the gate selector
to fetch a present, accessed, nonconforming 16-bit ring-zero code
descriptor with a 64 KiB limit. Push the original CS, return EIP and
EFLAGS in Intel frame order. Clear IF, TF and NT on entry. IRETD
reloads the caller's CS base from its own selector. Reject unsupported
selectors or descriptors before architectural commit. Intel 241430-004
chapters 14 and 25 describe the protected INT and IRET operations.

For 83 /0 and /2 on a word memory operand in real mode, sign-extend
the immediate byte, read the word, then write its sum. ADC consumes
the original CF. Commit arithmetic flags with the write and preserve
the addressing registers. See Intel 241430-004 ADD and ADC.

In protected mode support SS override CMP m16,imm8, CMP m16,imm16,
SUB m16,imm8, ES override TEST m8,imm8 and AND AX,imm16 in the
existing 16-bit addressing subset. Check both bytes of a stack word
before starting a transfer. Sign-extend the SUB immediate and update
arithmetic flags on write completion. See Intel 241430-004 CMP, SUB,
TEST and AND.

Support protected PUSH word ES:[r/m16] through the cached ES base,
and MOV r16,SS:[r/m16] with a 16-bit stack. Validate source and
destination before requesting either transfer. For the near CALL and
PUSH stack writes check the word at wrapped SP-2. For near RET check
the word at SP. Keep the upper ESP and flags unchanged on PUSH.
See Intel 241430-004 PUSH, MOV, CALL and RET.

Enable the existing 03 /r ADD and 13 /r ADC register forms in
ring-zero protected mode. ADC consumes the incoming carry. Both
write the 16-bit destination and arithmetic flags without memory
access. See Intel 241430-004 ADD and ADC.

Allow OR AL,imm8 at CPL0, preserving EAX bits 31:8, updating SF, ZF
and PF and clearing CF and OF. AF is undefined. Register LMSW updates
CR0 bits 3:1 and can set PE but cannot clear it. A protected PUSH CS
checks both bytes of the destination at the wrapped SP-2 before any
write. See Intel 241430-004 OR, LMSW and PUSH.

ASSUMPTION: Nonzero 16-bit SHL, SHR and SAR clear the architecturally
undefined AF to match Unicorn 2.1.4 when PUSHF or INT saves FLAGS.
A masked count of zero and rotates preserve AF. Intel 241430-004
SAL/SAR/SHL/SHR leaves AF undefined for nonzero shifts.

Allow 16-bit PUSHA at CPL0 through the cached SS base, using the
real-mode store order and publishing SP after the eighth store.
16-bit POPA remains admitted. See Intel 241430-004 PUSHA and POPA.

ASSUMPTION: The supported SS is a 16-bit expand-up segment with limit
FFFFh. Stop precisely, before any transfer, on PUSHA with SP below 10h
or POPA with SP above FFF0h, where the frame would wrap. The manual
lists #SS for a frame outside the limit. Wrapped behavior is not modeled.

At CPL0 with 16-bit segments, admit the register and memory ModR/M
forms of the ALU, group 1, TEST, XCHG, MOV, shift, group 3 and INC/DEC
opcodes that the decoder implements. ES, SS and DS overrides select the
segment for these forms. Check every operand byte against the selected
segment limit (DS, ES, or 64 KiB SS) before any access. DS and ES accept
null selectors and readable code segments. References through a null
DS or ES stop. Stores through a code segment stop. See Intel 241430-004
chapters 11 and 25, MOV, POP, LDS/LES and MOVS.

ASSUMPTION: 32-bit PUSH CS writes the zero-extended selector as a
dword. CS overrides on data accesses assume a readable code segment.

## General core (p5_core)

`p5_core` replaces the instruction-by-instruction admission of `p5_scalar`
with a general IA-32 core that has the pipelines, caches and system features
of the original Pentium. `p5_cpu` joins it with the data cache and the bus
unit behind the P5 pins. Sources: Intel 241430-004 (architecture, below "the
manual") and 241428-003 (hardware, below "the data book").

| Module | Function |
|---|---|
| `p5_prefetch`, `p5_btb`, `p5_d1`, `p5_uop`, `p5_agu` | Code cache, prefetch queue, branch target buffer, decode and pairing, addresses |
| `p5_core` | Pipeline control, microcoded sequencer, exceptions, system state |
| `p5_x86_alu`, `p5_fpu`, `p5_fpu_trans` | Integer and x87 arithmetic |
| `p5_mmu`, `p5_tlb` | Translation |
| `p5_dcache`, `p5_biu` | Data cache, bus |
| `p5_perf`, `p5_apic` | Performance counters, optional local APIC |

### Pipelines

Five stages: prefetch, D1, D2, EX and WB. D1 removes prefixes one per clock,
decodes two instructions and pairs them by the rules of data book ch. 2:
both simple, no register dependence between them (with the exceptions for
compares, pushes and pops), no displacement together with an immediate,
prefixes only on the U side, and shifts by one and near jumps only on their
allowed sides. Two accesses to the same data cache bank take a second clock.
An address register written in the clock before costs one clock (AGI).
Everything that is not a simple operation on cached operands runs in U as a
sequence of memory, I/O and register steps.

The BTB has 256 entries in four ways with two-bit counters. It is read in D1
with the address of the branch. `TR12` bits turn prediction, pairing and
fills off as the manual describes.

Differences from the chip's timing: a mispredicted branch costs three clocks
in either pipe (the P5 needs four in V); instructions may pair the first time
they run from the code cache; many microcoded instructions take more clocks
than the manual lists.
Results do not depend on any of this.

### Caches and bus

* Code cache: 8 KiB, two ways, 32-byte lines, valid or invalid. Data cache:
  8 KiB, two ways, write-back, MESI, no write allocation, two pipe ports.
* A store invalidates its line in the code cache and in the prefetch
  queue. A code miss first writes back a modified copy in the data cache.
* CR0.CD and NW, PCD and PWT, KEN# and WB/WT# act as in data book ch. 3.
* The bus unit runs single and burst cycles, locked sequences, interrupt
  acknowledge and special cycles, with BOFF#, AHOLD, HOLD, EADS# inquiries,
  parity and BUSCHK#. The write-back of a snooped line has its own path. It
  goes before every other cycle, also with AHOLD high, between locked cycles
  and before a cycle that BOFF# aborted (data book sec. 6.3.3.4 and 6.4).
* An inquiry that hits a line whose write-back is already on the bus causes no second
  one (fig. 6-28). HLDA follows HOLD also while BOFF# is low (ch. 5, HLDA), and
  HOLD waits for a lock only after the first locked cycle has started (sec. 6.3.3.3).
* No other write-back enters a locked sequence (sec. 6.3.3.4, note). A code miss
  waits for the lock to end. If the operand is on two pages, both lines leave the
  data cache before the first locked read (sec. 6.3.3.1.1).
* Accessed, Dirty and Busy bits are set in a locked read and write. The entry is
  read again, and only that bit changes (sec. 6.3.3 and 6.3.3.2).
* Not used or absent: NA# pipelining, SCYC, the cache and TLB test registers
  TR2 to TR11, JTAG, probe mode, self test, functional redundancy checking and
  dual processing (a feature of later parts).

ASSUMPTION: The second read of a descriptor does not repeat the checks of P and the
type. If S has changed, the byte just read is written back. Page-table entries are
checked again.

ASSUMPTION: Replacement in the data cache is LRU and prefers invalid ways. HIT#
answers for a line from the start of its fill, not only after KEN#. A snoop
write-back waits for HOLD and BOFF# to end. The bus unit drives A31-A3 for
it even with AHOLD high; the system ignores them.

### Instructions and system features

* An instruction has at most 15 bytes. Operand and address size are the CS
  D bit XOR the 66 and 67 prefixes.
* `p5_x86_alu` computes the 8/16/32-bit ADD, ADC, SUB, SBB, CMP, logic,
  INC, DEC, NEG, NOT, rotates, shifts, SHLD/SHRD, BT family and BSF/BSR.
* Real mode and protected mode at CPL 0 to 3 are supported. Code, data
  and stack segments may be 16 or 32-bit (D/B bit). Addressing covers all
  16-bit forms and 32-bit forms with SIB.
* Segment loads read the two descriptor dwords from the GDT or LDT. Data
  and stack loads set a clear Accessed bit with a dword write of the high
  descriptor word. Null selectors make DS, ES, FS and GS unusable. Every
  memory operand is checked against the segment type and limit
  (expand-up and expand-down) before its first transfer; a violation raises
  #GP(0) or #SS(0).
* `p5_mmu` translates 4 KB and 4 MB pages, with CR0.WP and Accessed and Dirty
  updates. The code cache has a TLB of 32 entries. The data cache has one of 64
  entries for 4 KB pages and one of 8 for 4 MB pages. All have four ways and
  pseudo LRU replacement (data book sec. 3.7.2). A page fault loads CR2 and pushes the P, W/R
  and U/S error bits.
* Interrupts and exceptions: INT n, INT3, INTO, BOUND, faults, and INTR at
  HLT, at any instruction boundary and between REP string iterations. Real
  mode uses the table at IDTR.base and checks IDTR.limit. Protected mode uses
  16 and 32-bit interrupt and trap gates, with a stack switch from the TSS
  when privilege rises. INTR is held off for one instruction after STI,
  MOV SS and POP SS (241430-004, STI and MOV).
  The error code has EXT set when the fault happens while delivering an
  external interrupt or an exception.
* A second fault during delivery raises #DF by the table in ch. 14. A fault
  while delivering #DF is shutdown, reported by a special cycle; NMI, INIT or
  reset end it.
* VM86 mode with IOPL checks, the CR4.VME redirection and CR4.PVI; call gates
  with parameter copy; task gates; nested ENTER; VERR and VERW.
* Debug registers with code, data and I/O breakpoints, single step, the TSS
  T bit and general detect; #AC; machine check with MSRs 0 and 1; NMI, SMI# with the
  state map of manual table 20-1 and RSM; INIT, FLUSH#, A20M#; branch trace
  cycles; time stamp and the two performance counters.
* Hardware task switches by far JMP, far CALL and IRET with NT, for 16 and
  32-bit TSSs. A fault after the new TSS is loaded is taken in the new task.
* Instructions: the whole one-byte integer map, and the P5 two-byte map
  including CMPXCHG, XADD, CMPXCHG8B, BSWAP, RDTSC, RDMSR, WRMSR and CPUID.
  Undefined encodings, and LOCK outside the forms the manual lists, raise #UD.

ASSUMPTION: CR4.VME and CR4.PVI are in Appendix H, which Intel withheld from
the manual. They follow Intel SDM volume 3 instead. Performance events of
microcoded instructions count when an access completes; a taken branch or
BTB hit counts once per branch; FLOPs count x87 arithmetic instructions.

### x87

`p5_fpu` has the 80-bit format, the three
precisions and four rounding modes, all six exceptions with their masked and
unmasked responses, stack faults, C1, and exact FPREM and FPREM1. An
unmasked exception is reported by the next waiting instruction: #MF with
CR0.NE, otherwise FERR# and a stop until IGNNE# or an interrupt.
Transcendentals are computed with about 120 bits and rounded once. Argument
reduction uses the 66-bit pi of manual sec. 6.2.8.

FNOP updates the instruction pointer (manual, FNOP) and FNSTSW AX does not
(measured on an Intel processor).

#### FPU pipeline

The common instructions are pipelined as in data book sec. 3.6. They issue
from U: PF, D1, D2, E (operands), X1, X2, WF (round, write the register), ER
(status word). An integer pair and an x87 instruction never issue together.

| Instruction | Latency / throughput in clocks |
|---|---|
| FADD, FSUB(R), FMUL, with register, m32real or m64real | 3/1; FMUL directly after FMUL one more |
| FLD m32real, m64real, ST(i); FCHS, FABS; FST ST(i) | 1/1 |
| FILD | 3/1 |
| FLD1, FLDZ; FST m32real, m64real | 2/2 |
| FCOM, FUCOM, FTST | 1 to issue; FNSTSW AX then waits 4 and takes 2 |
| FDIV with 24, 53 or 64-bit precision | 19, 33, 39 |
| FSQRT | 70 |
| FXCH | 0 in V behind a partner, 1 alone |

- Results bypass from X1 (loads and copies) and from WF (arithmetic) to E.
  FST has no bypass: it starts after the register was written (sec. 3.6.4).
- FXCH pairs behind FADD, FSUB, FMUL, FDIV, FCOM, FUCOM, FTST, FLD m32real, m64real
  or ST(i), FCHS and FABS (sec. 3.6.2). It exchanges two entries of a register
  map and moves no data. An integer instruction after such a pair waits a clock.
- FDIV and FSQRT continue in the background. Integer instructions run
  meanwhile, and the next x87 instruction waits.
- An instruction is safe when no exponent is beyond +-1FFEh and the inexact
  exception is masked. An unsafe one holds the next x87 instruction in E until
  its status is final (sec. 3.6.3), so an unmasked exception is always reported by
  the next waiting instruction, with the FIP and FDP of the faulting one.
- Everything else runs in the sequencer after the pipeline has drained: other
  x87 instructions, and the ones above when an operand is a NaN, a denormal or
  unsupported, infinite in arithmetic, a register is empty or occupied, FST would
  overflow or underflow, ES is set, or the access misses the data cache.
  These take more clocks than the manual lists.

ASSUMPTION: Two FXCH in a row do not pair. The data book (sec. 3.6.2) limits the
first instruction to the set above; a note in manual appendix F says that they
pair. Zero counts as a safe operand, which the data book does not discuss. FXCH
clears C1, also when paired. The TOP, tag and pointer updates happen in E.

ASSUMPTION: Where the manual is silent or general, `p5_fpu` follows the Intel
processor that produced `tb/x87_hw_vectors.txt.xz`:
- FLD of a single or double denormal with DE unmasked pushes the value and
  reports the exception. Manual sec. 7.1.11 only says operands do not change.
- Transcendental operands outside the defined range come back unchanged.
- Reserved environment fields read as ones.
- An unmasked stack fault in a transcendental clears C2.
A later processor supplied these vectors, so a P5 may differ in them, and in
the last place of a transcendental result.

With `FP_REF = 1`, set only by the replay bench, `p5_fpu` gives the results of
Unicorn (QEMU 5.0): only the ZE flag, no stack faults, FPREM and
transcendentals in double precision. `TSC_RETIRE = 1` makes RDTSC count
instructions for the same reason. Both are 0 in the processor.

### Local APIC

`APIC = 1` adds the local APIC of the 90 MHz and later parts (manual sec.
19.3, data book sec. 19.2). The 60 and 66 MHz P5 has none, so the default is 0.
It has the register page at FEE00000h, fixed, lowest-priority, NMI, SMI, INIT
and remote-read messages, the timer, LINT0/1 and the error interrupt.

ASSUMPTION: Messages use a parallel port instead of the three-wire serial bus,
so there is no arbitration cycle and no checksum. The timer base clock is
`clk`. The rest is listed in `src/p5_apic.sv`.

### Undefined values

ASSUMPTION: Memory access order and undefined values follow the QEMU and
Unicorn 2.1.4 reference where Intel leaves them open: CMPS reads ES:DI
first; memory shifts and rotates store even for a zero count; POP to a
memory operand computes ESP-based addresses after the increment; PUSH of a
segment register with a 32-bit operand writes a zero-extended dword;
logic, shift and multiply results clear AF; shift and rotate OF use the
last intermediate value; MUL and IMUL set SF, ZF and PF from the low
result; DIV leaves flags unchanged; BSF and BSR with a zero source leave
the destination unchanged. CS loads by far transfers and IRET do not set
the descriptor Accessed bit, as in the reference. Word SHLD and SHRD shift
dest:src:dest for counts above 16.

ASSUMPTION: The system raises INTR only at instruction boundaries where
the reference allows delivery (IF set, no STI, MOV SS or POP SS shadow).
