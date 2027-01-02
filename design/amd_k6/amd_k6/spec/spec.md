# Specification: AMD-K6, Models 6 and 7

## Sources

| Short | Document |
| --- | --- |
| DS | [20695H](https://www.ardent-tool.com/CPU/docs/AMD/K6/20695.pdf), AMD-K6 Processor Data Sheet, March 1998 |
| OPT | [21924D](https://www.ardent-tool.com/CPU/docs/AMD/K6/21924d.pdf), Code Optimization Application Note, January 2000. It covers the whole family; "3DNow!" parts do not apply |
| BIOS | [21329L](https://www.ardent-tool.com/CPU/docs/AMD/K6/21329l.pdf), BIOS Design Application Note, December 1999 |
| GUIDE | 21062E, AMD K86 Family BIOS and Software Tools Developers Guide, June 1997. Priorities of events, SMM of both processors |
| ID | [20734N](https://www.ardent-tool.com/CPU/docs/AMD/recognition/20734n.pdf), Processor Recognition, August 1999 |
| SYS | [21086C](https://www.ardent-tool.com/CPU/docs/AMD/21086.pdf), SYSCALL and SYSRET, May 1998 |
| PAT | [US 5,926,642](https://patents.google.com/patent/US5926642A/en), RISC86 Instruction Set, by J. G. Favor of AMD. It describes the core in detail. Where its sizes differ from DS (three short decoders, eight return addresses), DS holds |
| SCH | [US 6,195,744](https://patents.google.com/patent/US6195744B1/en), Unified multi-function operation scheduler, by J. G. Favor and others of AMD. The same scheduler with its logic equations (tables B.1 to B.62) |
| MEM | [US 5,960,463](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/5960463), Cache controller with table walk logic, AMD. The memory control behind the caches and TLBs. SCH cites it with a wrong number (5,960,464) |
| SEQ | [US 6,336,178](https://patents.google.com/patent/US6336178B1/en), Internal instruction set with an emulation code sequencer, by J. G. Favor and W. L. Stiles of AMD. The microcode sequencer and what it substitutes in operations |
| SMC | [US 5,826,073](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/5826073), Self-modifying code handling system, by J. G. Favor and A. Ben-Meir of AMD |
| MPR | [Microprocessor Report 10-14](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/101406.PDF), 28 October 1996 |

## Differences from the K5

K5 values are from its [specification](../../../amd_k5/amd_k5/spec/spec.md).

| | K5 | K6 | Source |
| --- | --- | --- | --- |
| Origin | AMD's own design | NexGen Nx686 with a new bus and MMX | MPR |
| L1 caches | 16 KB code, 8 KB data | 32 KB code, 32 KB data, both two-way | DS 2.3 |
| Cache organization | A tag for each 32-byte line; found by linear address | 64-byte sectors: one tag, two lines, each with its own state; the second line is prefetched | DS 2.3 |
| Replacement | Not compared | Code: least recently used; data: least recently allocated | DS 8.6 |
| TLBs | 128 entries of 4 KB, 4 of 4 MB, shared | Code 64 entries, data 128 entries two-way | DS 2.3, ID table 19 |
| Predecode | Five bits: start, end, opcode, ROP count | Five bits: distance to the next instruction (three), length depends on the D bit, mod r/m byte present | DS 2.3, PAT |
| Decode | Up to four ROPs from up to four instructions | Two short, **or** one long, **or** one vector instruction; always a group of four operations, filled with NOPs | DS 2.4 |
| Waiting for operands | Reservation stations at each unit | One central scheduler: 24 operations in six groups of four | DS 2.5 |
| Order | 16-entry reorder buffer | The scheduler itself | DS 2.5 |
| Operations per clock | Four dispatched and retired | Four decoded, six issued, four retired | DS 2.2, 2.5 |
| Renaming | Reorder buffer entries | 48 physical registers: 8 x86, 16 scratch, 24 rename | DS 2.2 |
| Integer units | Two ALUs, one with the shifter | X: everything; Y: 16- and 32-bit ALU operations | DS 2.6 |
| Memory units | Two load/store units | One load unit (2 clocks), one store unit, 7-entry store queue | OPT ch. 3 |
| Branch prediction | One bit and a target in each half line | 8192-entry two-level history, 16 targets of 16 bytes, 16 return addresses, seven branches open | DS 2.7 |
| x87 | Pipelined | Not pipelined: add and multiply take two clocks and start every two | DS table 1 |
| MMX | None | All instructions, one multimedia unit | DS 9.2 |
| Integer multiply | 4 clocks, pipelined | 2 to 3 clocks, not pipelined | OPT table 11 |
| Clock ratios | 1.5, 1.75, 2 | 2 to 5.5 in steps of 0.5, by BF2 to BF0 | DS table 13 |
| Pins gone | Has them | BUSCHK#, PEN#, IERR#, FRCMC#, R/S#, PRDY | DS ch. 5 lists none |
| Pins new | BF1 and BF0 only | VCC2DET, BF2 | DS 5.50, 5.9 |
| Machine check | Raised by BUSCHK# or parity | Never raised; the registers can only be written | DS 3.1 |
| CR4 | VME, PVI, TSD, DE, PSE, MCE, GPE | The same without GPE | DS figure 19 |
| Write allocate | By MSR ranges | By the last filled page, a valid sector, or a limit in WHCR | DS 8.7 |
| Cache test registers | Array access through MSRs | None; TR12 can only disable the L1 caches | DS 3.1, BIOS p. 3 |
| Test port | RUNBIST | HIGHZ; no RUNBIST | DS table 40 |
| Self-test | Only when asked for at reset | Always after reset, about 295,000 processor clocks | DS 11.1 |

## Structure

The K6 has six pipeline stages (DS 2.2). This table is the contract for the RTL.

| Part | Contract | Source |
| --- | --- | --- |
| Fetch | 16 bytes per clock from the code cache or branch target cache, anywhere within 32 bytes; a 16-byte buffer refilled by words and flushed at a taken branch | DS 2.4 |
| Short decoders | Two; instructions up to 7 bytes, 0 to 2 operations each. x87 and MMX only in the first | DS 2.4 |
| Long decoder | One instruction up to 11 bytes, up to 4 operations | DS 2.4 |
| Vector decoder | First group from logic, the others from ROM; also exceptions and interrupts | DS 2.4 |
| Instruction classes | Decode type and operations of every opcode as printed | DS tables 10 to 12 |
| Scheduler | 24 operations; issues up to six per clock: load, store, X or MMX, Y, x87, branch; retires up to four, x86 instructions in order | DS 2.5 |
| Bumping | An operation in stage 0 of unit X or Y whose source is not issued yet goes back to waiting and is issued again, to any free unit | OPT table 2, note 5; SCH table B.43 |
| Load unit | Two clocks; hits pass an earlier miss; data comes from the store queue without delay | OPT ch. 3 |
| Store unit | Address, then data; also LEA and the ESP update of PUSH, one clock | OPT ch. 3 |
| Store queue | Seven entries of up to 64 bits | OPT ch. 3 |
| Load immediate | Needs no unit; the value is ready at once | OPT table 2, note 3 |
| Mispredicted branch | 1 to 4 clocks, see C23 | OPT table 12 |
| Bus | The seven states of DS figure 44, pipelined by NA#; burst order of DS table 21 | DS ch. 6 |

## Decoding

These rules decide which instructions decode together. `tb/test_decode.py` has a
case for each.

| Rule | Source |
| --- | --- |
| The length for the second decoder comes from predecode bits. There are none if the length needs more than three bytes, bytes of the next line, exceeds seven, or for `[ESI]` without displacement (its code means a 16-bit address in 16-bit code) | OPT ch. 5 |
| Without predecode bits an instruction is long decoded; MMX and x87 instructions are vector decoded | OPT ch. 5 |
| In 16-bit code, an instruction whose length depends on the D bit decodes alone | PAT |
| A branch ends the clock, taken or not | PAT |
| MMX, x87, ADC and SBB need the first decoder | DS 2.4, PAT |
| One prefix and its instruction decode in one clock. With more prefixes each takes a clock. 0Fh is no prefix | OPT table 10 |
| LOCK, and REP with a string instruction, force a vector decode | PAT |
| The vector decoder passes the immediate in t2, displacement in t1, address in t6 and the next EIP in t7 | PAT |
| Branch history: 8192 two-bit counters, indexed by four address bits and the last nine directions | PAT |

## Scheduler and integer units

The contract for `src/k6_sched.sv`, `k6_operand.sv`, `k6_rux.sv` and `k6_ruy.sv`.

| Rule | Source |
| --- | --- |
| Six rows of four entries. Groups enter row 0, move down one row per clock if the next is free, and retire from row 5 | SCH |
| Each clock the oldest waiting load, store and register operation, and the next one that unit Y can run, are issued without a look at their operands | SCH tables B.29, B.30 |
| Operands are fetched one clock later, in stage 0, from the youngest older operation that writes the register, from a result bus, or from the register file | SCH tables B.34 to B.45 |
| If that operation does not write all needed bytes, the reader waits until the register file has them | SCH, "Commitment to the register file" |
| Registers are written by an operation as soon as all older ones are finished: from row 5, or from row 4 if row 5 has nothing left to write | SCH table B.53 |
| Store data is fetched in stage 2 of the store | SCH table B.46 |
| Loads take stages 1 and 2, LEA and the address of a store stage 1. A load waits in stage 2 for the addresses of older stores | OPT ch. 3, SCH table B.40 |
| Operations that read flags get them in row 3, one clock after the operation that sets them. Their group moves on once they have the flags | SCH tables B.48, B.49 |
| Writes of special registers cannot be undone; they execute in row 4 | SCH table B.51 |
| The oldest unresolved branch is resolved in any row, once its flags are there, also in the clock in which a unit computes them. After a wrong prediction all younger operations are discarded at once, from the pipes, the store queue and the parked load too, and the decoders start again. If x87 operations are among them, the branch waits for row 4 and they go when its group retires, as in SCH tables B.50 and B.61 | C23 |
| Microcode groups: one flag reader, no flag writer before it; one branch, no flag writer behind it, no special register write beside it; one special register write | SCH, "Status flags" |

Rules for microcode that follow from this and are not printed: no special
register write before a flag reader in one group; no operation bound to unit X
before a flag reader that needs bytes of two writers, one of them in the group.

## Caches, TLBs, load and store path

The contract for `src/k6_fetch.sv`, `k6_icache.sv`, `k6_dcache.sv`, `k6_tlb.sv`,
`k6_lsu.sv`, `k6_storeq.sv` and `k6_mem.sv`.

### Organization

| Rule | Source |
| --- | --- |
| Each cache: 32 KB, two ways, 256 sectors of 64 bytes per way. A sector has one tag and two 32-byte lines | DS 2.3, 8, ID table 19 |
| Each data line is modified, exclusive, shared or invalid; each code line valid or invalid | DS 8.1, figure 68 |
| A miss with a matching tag fills the line and leaves the other as it is. A miss without one replaces the sector: the other line becomes invalid | DS 8.6 |
| Replaced is the least recently used code sector, and the least recently allocated data sector | DS 8.6 |
| After a code sector replacement for the first line of a sector the second is fetched too, not the other way round. Data lines are not prefetched | DS 8.8 |
| No line is in both caches. A code miss writes back and invalidates the data line; a data miss, read or write, invalidates the code line | DS 8.10, table 32; MEM |
| Code TLB: 64 entries, direct mapped. Data TLB: 128 entries, two ways | ID table 19 |
| 4-Mbyte pages have TLBs of their own | DS p. 42 |

### Load and store units

| Rule | Source |
| --- | --- |
| A load that hits takes two clocks, one per clock can start. Data comes from the cache or, without delay, from the store queue | OPT ch. 3 |
| Loads that hit pass one earlier load that missed | OPT ch. 3 |
| Loads and stores that cross an 8-byte boundary take one clock more; the store takes two entries of the queue | OPT table 13, SCH |
| The queue holds seven entries of up to eight bytes, first in, first out | OPT ch. 3, SCH |
| A store commits when everything older has finished, from row 5 or 4, one entry per clock. Its cache look-up is one stage, its write the next; the rest is independent of the scheduler | SCH VIII.A, table B.55 |
| A group leaves row 5 when its stores have committed | SCH table B.56 |

### Data cache states (DS tables 30 and 31)

| Before | Access | Bus | After |
| --- | --- | --- | --- |
| Invalid | Read, cacheable | Burst read | Shared if PWT or WB/WT# is low, else exclusive |
| Invalid | Read, not cacheable (CACHE# or KEN# high) | Single read | Invalid |
| Invalid | Write with write allocate | Burst read | As above, then as a write hit |
| Invalid | Write without | Single write | Invalid |
| Shared | Write | Single write, and the cache | Shared if PWT or WB/WT# is low, else exclusive |
| Exclusive, modified | Write | None | Modified |
| Any | Inquire, INV = 0 | Burst write if modified | Shared |
| Any | Inquire with INV = 1, internal snoop, FLUSH#, WBINVD, replacement | Burst write if modified | Invalid |
| Any | INVD | None | Invalid |

| Rule | Source |
| --- | --- |
| Not cacheable: CR0.CD, PCD of the page with paging on, TR12.CI. The cache is still looked up | DS 8.3, tables 28 and 29 |
| CR0.CD = NW = 1: writes that hit stay in the cache | DS 8.3 |
| Write allocate, if cacheable: the page of the last fill (CCR), a sector with a matching tag, or below WHCR.WAELIM times 4 Mbytes. The limit does not count for A0000h to FFFFFh, nor for 15 to 16 Mbytes unless WAE15M is set | DS 8.7 |

### Memory control

| Rule | Source |
| --- | --- |
| One state machine does one job at a time. Order: data write, data read, code read, walk for the data TLB, walk for the code TLB | MEM |
| An inquiry does not wait for a job, as in MEM, because HIT# is due at the next edge of CLK: it takes one clock of the caches, in which the state machine stands still | DS 5.23 |
| A TLB miss walks the tables in memory. Entries are never cached; a cached line that holds one is written back and invalidated first | DS 8.4, LOCK# |
| If A or D has to be set, the entry is read again and written in one locked sequence | MEM, DS LOCK# |

### Self-modifying code

| Rule | Source |
| --- | --- |
| When a store commits, bits 19:5 of its address are compared with both lines of the code of each younger group, and with the instruction buffer | SMC, SCH table B.52 |
| On a match the store waits until its group is in row 5. The group retires, everything behind it is discarded, and fetching starts again behind it | SMC |
| Fetches of a line are void while a store to it is on its way to memory | SMC claim 25 |

## Microcode

The contract for `src/k6_useq.sv`, `k6_sys.sv`, the ROM made by `ucode/asm.py` from
`ucode/k6.py`, and the checks in `k6_lsu.sv` and `k6_decode.sv`. The text of AMD's ROM is not
published (A3); its machine is.

### Sequencer

| Rule | Source |
| --- | --- |
| The ROM gives four operations and one sequencing field per clock. The field selects the next address: branch, call, return from a call, or return to the decoders | SEQ, figure 7 |
| One branch operation in a group makes it conditional. The field holds the predicted way, the operation the other one | SEQ |
| Calls have one level. The branch operation of the group holds the return address | SEQ |
| The decoders make the first group of the instruction, and wait until its last group has entered the scheduler | SEQ |
| An environment kept from the decoding of the instruction fills in register numbers, operand, address and stack size, segment, and the lock of a read-modify-write | SEQ |
| A wrong branch, or a fault, starts the sequencer at the other address, or at the fault handler. One default handler, and one alternative that counts until the end of the instruction | SCH VIII.C, tables B.59, B.62 |
| Each group in the scheduler keeps the environment, the return address and the address of the next instruction, so that a wrong branch finds them again | A33 |
| Nothing enters the scheduler behind a write of a special register until it has executed | A34 |
| A store that hits younger code lets its instruction finish | A35 |

### Segments and faults

| Rule | Source |
| --- | --- |
| Segment registers 0 to 5 as in x86, 6 HS (temporary), 8 and 9 TS (descriptor table), 10 LS (linear), 11 MS (emulation memory) | SEQ |
| 7 is the task state segment. In TS bit 31 of the address selects the LDT, where the selector check puts it | A36 |
| MS selects by address bits 31:28: 1 I/O space, 2 special cycles, 3 interrupt acknowledge | A37 |
| The load and the store unit check limit, type and, at CPL 3, alignment, then translate. Segments 6 and above count as supervisor | PRM ch. 6, A36 |
| Operations CDA and CIA check an address without an access: data, and a jump target against the code limit | SEQ |
| Instructions behind the code limit are not decoded; a jump to such an address faults at the jump if it is taken | SEQ |
| Descriptors are loaded by CHKS, WRDL and WRDH, and by WRDR in real mode | SEQ |
| Code that goes on behind offset FFFFh in real mode faults with exception 13. Only the targets of jumps with 16-bit operands wrap | PRM 14.7 |
| An operand that goes beyond offset FFFFh faults with 13, on the stack with 12. Offsets wrap before the check, between instructions and between the words of the stack | PRM ch. 14 |
| An interrupt that finds no room for its frame (SP = 1, 3, 5) ends in shutdown | PRM ch. 14 |
| A misaligned operand on the bus: one that crosses 4 bytes takes two cycles, unless it comes from a line fill | DS 5.41, tables 20 and 22 |
| OUT ends when its cycle has ended; memory writes before it are on the bus first | PRM ch. 8 |
| Real mode loads change base and selector only. A load of CS makes it writable | A38 |
| LOCK#: the line is written back and invalidated, then read and written on the bus | DS 5.32 |
| Protected mode: descriptors are read through TS, inner stacks and new code are checked in HS before the registers change. All checks of a far transfer, interrupt or return come before the first change of a register that a program sees | PRM ch. 6, 9; A39 |
| The access byte of each segment register is kept, so that a return to an outer level clears data segments that this level may not use | PRM RET, IRET |
| An exception while another one is delivered: exception 8 for the pairs that Intel lists there, else the second one with bit EXT in its code, and shutdown if exception 8 fails too | PRM 9.9.8 |
| A selector beyond the limit of its table is exception 13, a task state segment that is too short exception 10. LAR, LSL, VERR and VERW clear ZF instead | PRM ch. 9, LAR |

### Tasks

A switch comes from JMP or CALL to a task state segment or task gate, an interrupt or exception through a task gate, or IRET with
NT. The order, from PRM ch. 7 (tables 7-1 and 7-2):

1. In the old task: rights and presence of the gate; type (available, for IRET busy), presence and limit of the new segment (67h, 16-bit 2Bh);
   then every address that will be written in the old and new segment and in the GDT is checked. A fault up to here changes nothing.
2. EIP, EFLAGS, the general and the segment registers go to the old segment. JMP and IRET clear its busy bit; CALL and interrupts leave it
   and write the link. All but IRET set the new one's busy bit.
3. TR, CR3 (32-bit segments, with paging on), LDTR, registers and EFLAGS are loaded, CR0.TS is set, the local breakpoints of DR7 are cleared.
4. In the new task: LDT, CS, SS, ES, DS, FS, GS, then EIP against the limit, the error code on the new stack, and at last exception 1 if
   the T bit is set. A fault here is reported in the new task, with its EIP. Wrong segments give exception 10 with the selector.
   Before SS is valid only a handler in a task of its own can run; without one the processor shuts down.

### V86 mode, VME and PVI

| Rule | Source |
| --- | --- |
| Entered by IRETD at level 0 or by a task switch to a 32-bit segment, with VM in the image. At levels 1 to 3 IRETD ignores VM | PRM 23.2 |
| Level 3, segments as in real mode: base = 16 x selector, limit FFFFh | PRM 23.1 |
| Interrupts leave it only to nonconforming code of level 0, else exception 13 with the selector. GS, FS, DS, ES are pushed first, then become null | PRM 23.3 |
| CLI, STI, PUSHF, POPF, INT n and IRET need IOPL 3, else exception 13. IN and OUT look only at the permission map | PRM 23.3 |
| CR4.VME, IOPL below 3: CLI, STI, and PUSHF, POPF, IRET with 16-bit operands use VIF in place of IF; the 32-bit forms still fault. Enabling interrupts while VIP is set, or TF in the image, is exception 13. The pushed image has IOPL 3 | PRM ch. 22 |
| CR4.VME: INT n takes the 8086 way through the table at address 0 if its bit in the redirection map (32 bytes below the permission map) is 0; else IOPL decides as before | PRM ch. 22 |
| CR4.PVI, level 3, IOPL below 3: CLI and STI change VIF; STI with VIP is exception 13. PUSHF and POPF stay as they are | PRM ch. 22 |
| RF ends when the instruction after the one that loaded it is complete | PRM 17.3 |

## Events, debugging and system management mode

The contract for `src/k6_events.sv`, `k6_debug.sv`, `k6_sys.sv`, their microcode in `ucode/events.py`, and `src/k6_chip.sv`.

### Events between two instructions

| Rule | Source |
| --- | --- |
| An event is taken only between two x86 instructions, or between two iterations of a string instruction | GUIDE table 8, PRM 9.1 |
| Order: exceptions of the instruction before; debug traps; FLUSH#, SMI#, INIT, NMI, INTR, STPCLK#; then an execution breakpoint and the other faults of the next instruction. An SMI# that traps an I/O instruction comes before its debug trap | GUIDE table 8, DS 10.7 |
| MOV SS and POP SS hold back every event, and STI that sets IF holds back INTR, until the next instruction is complete | DS 5.36, PRM 9.4, STI, A84 for SMI# |
| INTR counts with IF = 1. Two locked acknowledge cycles read the vector | DS 5.30, 6.6 |
| NMI is vector 2. Another one is remembered, and waits until an IRET is complete | DS 5.36 |
| INIT starts at FFFFFFF0h with the register values of RESET, but keeps the caches, x87 and MMX registers, the model-specific registers, the time stamp counter, the base of SMM, and CR0.CD and NW. FLUSH# and SMI# stay pending | DS 7.4, 5.29 |
| FLUSH# writes back and invalidates both caches, then runs the flush acknowledge cycle (BE# = EFh) | DS 5.22 |
| HLT: halt cycle (BE# = FBh, A4 = 0), then nothing until INIT, NMI, SMI#, or INTR with IF = 1. FLUSH# is served, and the halt cycle runs again after it | DS 12.1 |
| STPCLK#: all writes done and EWBE# low, stop grant cycle (BE# = FBh, A4 = 1), then nothing until STPCLK# is high. Edges of the other inputs are remembered. At least one instruction runs before the next grant | DS 12.2 |
| Shutdown is left by NMI, INIT, SMI# and RESET | DS 5.44 |

The decoders take an event. In place of the next instruction they give away one that has only a routine in the ROM, with the address of the next
instruction. So an event passes through the scheduler like an instruction: all older ones finish before it, and a wrong branch or a fault
before it removes it; the event then still waits (A63).

### Debugging

| Rule | Source |
| --- | --- |
| Execution breakpoints and accesses to debug registers with GD = 1 are faults, before the instruction. Data and I/O breakpoints, single step and bit T of a task are traps, after it | DS 11.5 |
| B3 to B0 are set for each breakpoint whose condition is met, also without its enable bits; the exception needs one that is enabled | DS 11.5, DR6 |
| RF = 1 hides execution breakpoints for one instruction | PRM 11.3.1.1 |
| GD is cleared when a debug exception is raised | DS 11.5, DR7 |
| I/O breakpoints need CR4.DE = 1. DR4 and DR5 are DR6 and DR7 with DE = 0, and exception 6 with DE = 1 | DS 11.5, table 41 |
| LE and GE change nothing | DS 11.5 |
| String instructions trap after each iteration | PRM 11.3.1.4 |
| Single step: after each instruction that began with TF = 1 | DS 11.5, A65 |

### System management mode

| Rule | Source |
| --- | --- |
| Entry: all cycles done and EWBE# low, SMIACT# low, the state is written to the map of DS table 34, then DS table 33 gives the registers; CR4 = 0 | DS 10.2, 10.3, 5.43, GUIDE table 30 |
| In it A20M# does nothing, SMI# and INIT wait until RSM, NMI until an IRET or RSM | DS 5.1, 5.42, GUIDE |
| RSM (0Fh AAh) loads what the map holds, and SMIACT# is high after its last cycle. Outside of SMM it is exception 6 | DS 10.1, 5.43 |
| RSM shuts down if the new base is not a multiple of 32 Kbytes, a reserved bit of CR4 is set, PG without PE, or NW without CD | DS 10.5, 5.44 |
| Bit 0 of the halt restart slot tells that SMM was entered from Halt. If it is set at RSM, the processor halts again, with a halt cycle | DS 10.6 |
| I/O trap dword: port in 31:16, REP bit 3, string 2, valid 1, input 0. If the I/O restart slot holds FFh at RSM, the I/O instruction (for strings: its last iteration) runs again | DS 10.7, 10.8 |
| A debug trap of that I/O instruction waits until after RSM; if the instruction runs again, that run gives the trap | DS 10.9 |
| Revision identifier 00030002h | DS 10.4 |

### Model-specific registers and CPUID

| Rule | Source |
| --- | --- |
| RDMSR and WRMSR at level 0: MCAR (0h), MCTR (1h), TR12 (Eh), TSC (10h), WHCR (C0000082h). Any other number is exception 13 | DS table 5 |
| RDTSC at all levels, with CR4.TSD = 1 only at level 0 | DS 3, CR4 |
| CPUID at all levels: the values of "Identification and reset" | ID table 19 |

## Floating-point unit

The contract for `src/k6_fpu.sv` and the units inside it, for the x87 part of `src/k6_sched.sv`, and for `ucode/x87.py`.

### Structure

| Rule | Source |
| --- | --- |
| The unit has its own registers and its own commit unit. The scheduler issues x87 operations in order to it over a bus of their own, and needs no result back | SCH, OPT "Floating-Point Unit" |
| It may report an operation as complete at once, long before it has computed or committed it. The scheduler then retires the operation without changing anything | SCH |
| One adder, one multiplier, one divide and square root unit; one operation at a time. Two clocks from the operands to the result for the common ones, FADD, FSUB and FMUL among them, and a new one every two clocks | DS 9.1, OPT table 1 |
| FSIN, FCOS, F2XM1, FPATAN, FYL2X, FYL2XP1, FPREM, FPREM1, FSQRT, FSCALE and FRNDINT are one operation each, so the unit has a sequence control of its own. FPTAN, FSINCOS, FXTRACT, FBLD, FBSTP, the 80-bit loads and stores and all control instructions come from the main ROM | DS table 11 |
| Loads go through the load unit, stores of single and double numbers are one operation of the store unit, which gets the converted number from the FPU | DS table 11 |
| x87 instructions need the first short decoder and pair with an integer instruction | DS 2.4 |

How the unit takes back what a wrong branch or a fault cancels is not published (A87). Here an operation enters a window of eight entries.
It computes as soon as those before it have, writes the registers at once, and leaves the old value in its entry. An entry is free when
the scheduler has retired it. If the scheduler cancels operations, the unit puts the old values back, one entry per clock, the youngest first.
FNCLEX, FNINIT, FPTAN, FSINCOS, FXTRACT, FRSTOR's register loads, and FXCH with an empty register, change more than an entry can hold. They start only when the scheduler has retired them.

### Results

| Rule | Source |
| --- | --- |
| IEEE 754 results in all four rounding modes; precision control for add, subtract, multiply, divide and square root | DS 3, PRM ch. 15 |
| Invalid, zero-divide and denormal exceptions, if unmasked, prevent the operation; overflow, underflow and precision come after it. Unmasked overflow and underflow give a result with an exponent moved by 24576, or no store | PRM ch. 16 |
| Tiny is decided after rounding | PRM ch. 16, A88 |
| Numbers inside the unit have 68 bits of significand and 17 of exponent. Transcendental results are within one unit in the last place of the host's | A89 |
| FSIN, FCOS, FPTAN and FSINCOS reduce by a pi of 66 bits; beyond 2^63 they set C2 and change nothing | PRM FSIN, A90 |
| C1 is cleared by every instruction but the control instructions and FNOP, and set by a rounding up and a stack overflow | `failure_notes/2026-11-29-x87-c1-fprem-nan-condition-codes.md` |
| Instruction and data pointer and opcode are those of the last instruction that is not a control instruction; the data pointer changes only with a memory operand | PRM ch. 15 |
| After RESET: control word 0040h, status 0000h, tags 5555h, registers and pointers 0. INIT changes nothing | DS table 26, 7.4 |

### Errors

| Rule | Source |
| --- | --- |
| An unmasked exception is reported at the next waiting x87 instruction or WAIT, before that one changes anything or accesses memory. FNINIT, FNCLEX, FNSTCW, FNSTSW, FNSTENV and FNSAVE do not wait | DS 5.27, PRM ch. 16 |
| CR0.NE = 1: exception 16 | DS 9.1 |
| CR0.NE = 0: with IGNNE# low the instruction runs; with IGNNE# high it waits for IGNNE#, or for an SMI#, INIT, NMI or INTR, which is taken first | DS 5.27 |
| FERR# falls at the instruction that meets the exception, whatever NE and IGNNE# are, and rises when no unmasked exception is left: FNCLEX, FNINIT, FNSAVE, FNSTENV, or FLDCW, FLDENV, FRSTOR that mask or replace it | DS 5.21 |
| CR0.EM or TS: exception 7 for every x87 instruction; MP and TS: also for WAIT | PRM 9.9.7 |
| While all exceptions are masked nothing has to wait. Otherwise a waiting instruction stays in the decoder until all older x87 operations have been computed | A91 |
| An operand of several parts (10 bytes, environment, image of FNSAVE) does not wrap at 64 Kbytes. Every part is checked before memory or a register changes | PRM ch. 5, as for LES |
| Exception 7 comes before 16, and both before exception 6 of an unlisted encoding | PRM ch. 14, A93 |
| The environment has four formats, by operand size and mode. Real mode, V86 mode and SMM have linear addresses, the others selectors and offsets | PRM ch. 15, A94 |

## Multimedia unit

The contract for `src/k6_mmx.sv` and for the parts of the decoders, the scheduler and the
floating-point unit that MMX adds.

| Rule | Source |
| --- | --- |
| The 57 instructions of MMX. Each takes one operation, plus a load for a memory operand; MOVD and MOVQ to memory are a store operation | DS table 12, OPT table 7 |
| One multimedia unit in the pipeline of register unit X | DS 2.6, C2 |
| All operations take one clock, PMULLW, PMULHW and PMADDWD two, and one multiplication starts per clock | OPT table 1, A99 |
| MM0 to MM7 are the low 64 bits of the x87 registers, by physical number. A write sets bits 79:64 to ones | DS 9.3, PRM |
| An MMX instruction other than EMMS sets TOS to 0 and marks all registers valid. EMMS marks all empty; TOS becomes 0 | PRM |
| Status word, control word and the x87 pointers stay | PRM |
| CR0.EM gives exception 6, else CR0.TS exception 7, else a waiting x87 exception is reported first | PRM, DS 9.3 |
| Shift counts of the width of an element or more give zero, or for arithmetic shifts the sign | PRM |
| The 32-bit forms of PUNPCKL read four bytes from memory | OPT table 7 |
| A faulting MMX instruction changes no register, tag or TOS | PRM |
| Without predecode bits an MMX instruction is vector decoded: its own operations, then one group of the ROM | OPT ch. 5, A96 |
| MOVD between an MMX and an integer register: a store operation and a load operation through emulation memory. The scheduler makes two register operations of unit X of them; no memory is accessed | DS table 12, C6, A100 |
| INIT keeps the MMX registers, RESET clears them | DS 7.4, table 26 |

## Branch prediction

The contract for `src/k6_bpred.sv`, `src/k6_btc.sv` and their places in the core. A prediction changes clocks
only, never a result.

| Rule | Source |
| --- | --- |
| Branch history table: 8192 counters of two bits, no tags, indexed by four address bits of the branch and the directions of the last nine conditional branches. Targets are not stored | DS 2.7, PAT |
| A counter of 2 or 3 predicts taken. A taken branch counts it up, one not taken down, without wrapping | PAT, C22 |
| The history shifts in the predicted direction when a conditional branch is decoded (Jcc, LOOP) | PAT, A103 |
| The branch takes its index and counter with it to row 4, where the counter is written. After a wrong prediction the history is that before the branch and the true direction | PAT |
| Return address stack: 16 entries in a ring with one pointer. A near CALL, direct or indirect, pushes; a near RET pops and the decoders go on at that address, or behind the RET if nothing has been pushed there | DS 2.7, PAT, A104 |
| Each group carries the pointer, and a wrong branch restores it | PAT |
| A near RET compares the address that it has loaded with the prediction in t7. If they differ, WRIP sends the decoders there | A105 |
| Branch target cache: 16 entries of up to 16 bytes with their predecode bits, direct mapped by bits 4:1 of the linear address behind the branch. For a PC-relative branch of a short decoder that is predicted as taken, a hit fills the instruction buffer at once, so that no clock is lost | DS 2.7, PAT, A106 |
| The whole cache is emptied by a miss or an invalidation of the code cache, a miss or an invalidation of the code TLB, and a change of A20M# or user level | PAT, A107 |
| An entry whose code a committing store writes to is not used | A107 |
| Up to seven branches are open: one in each row of the scheduler and one in the decoders | DS 2.7 |
| LOOPE, LOOPNE, JCXZ and the branches of the ROM have the prediction that the ROM holds | A108 |

## Bus unit and pins

The contract for `src/k6_biu.sv` and `src/k6_pins.sv`. "Edge" is a rising edge of CLK.

### Cycles

| Rule | Source |
| --- | --- |
| Seven states: Idle, Address, Data, Data-NA# Requested, Pipeline Address, Pipeline Data, Transition. Two cycles at most are under way | DS 6.2, figure 44 |
| ADS# lasts one clock. BRDY# or BRDYC# is sampled from the edge after the one that ends ADS# | DS 5.3, 5.11 |
| Four transfers for a line fill or write-back, one for everything else, also for a read with CACHE# low if KEN# is high | DS 5.11, 5.31 |
| Quadwords of a burst come in the order of DS table 21; a write-back starts at quadword 0 | DS 6.3 |
| KEN# and WB/WT# are sampled at the first BRDY# or, if earlier, at NA# | DS 5.31, 5.52 |
| NA# is sampled in each clock of a cycle in which BRDY# may be, except the first one after the ADS# of a second cycle. One clock is enough | DS 5.34 |
| With NA#, the next ADS# may come at the next edge. Between a read and a write whose cycles overlap, in either order, the data bus rests for one clock (Transition) | DS 6.2, 5.17 |
| Write data comes one clock after ADS# and changes after each BRDY# | DS 5.17 |
| A misaligned operand takes two cycles, the lower bytes first | DS tables 20 and 22 |
| M/IO#, D/C#, W/R#, CACHE# for each kind of cycle; BE# and A4 for special cycles | DS tables 18, 19, 24 |
| Interrupt acknowledge: two locked reads of address 0 with BE# = EFh, then FEh | DS table 23 |
| PCD = CR0.CD, or the PCD bit with paging on; PWT = the PWT bit with paging on. CACHE# is low for write-backs and for cacheable reads that are not locked | DS tables 27 to 29 |
| LOCK# falls with the first ADS# of a sequence, rises at the last BRDY# of its last cycle, and is high for at least one clock before the next sequence | DS 5.32 |
| SCYC is high in locked sequences with a misaligned operand | DS 5.41 |
| BREQ is high with ADS# and while a cycle waits | DS 5.13 |

### Other bus masters

| Rule | Source |
| --- | --- |
| BOFF# stops all cycles at once, also against BRDY# in the same clock. All of them start again from their first transfer | DS 5.10 |
| HOLD: the cycles under way and a locked sequence end, then HLDA rises one edge after the last BRDY#, or one edge after HOLD. It falls one edge after HOLD; ADS# may come with it | DS 5.25, 6.5 |
| AHOLD takes only the address bus. Then only the write-back of an inquired line starts | DS 5.5 |
| Floated from the edge at which BOFF# is sampled or HLDA rises: address, AP, BE#, data, DP, ADS#, ADSC#, CACHE#, D/C#, LOCK#, M/IO#, PCD, PWT, SCYC, W/R#. By AHOLD: address and AP | DS tables 15 and 16 |
| EADS# is sampled from the second edge after AHOLD, BOFF# or HLDA; not at the edge after another EADS#, and not while HITM# is low | DS 5.19 |
| HIT# and HITM# answer at the next edge. HIT# stays until the next inquiry, HITM# until one edge after the last BRDY# of the write-back | DS 5.23, 5.24 |
| The write-back of the inquired line comes before every other cycle, also before those that BOFF# stopped, and with LOCK# low in a locked sequence | DS 6.5 |
| A line that is being written back already is not written twice, although HITM# falls | DS 5.24 |
| INV = 1 invalidates in both caches; INV = 0 makes a data line shared and leaves a code line | DS table 32 |
| Parity is even. APCHK# answers one edge after EADS#, PCHK# one edge after BRDY#, for one clock; for bytes with BE# low, for all in a line fill, and not for the first interrupt acknowledge cycle | DS 5.7, 5.18, 5.37 |
| EWBE# is sampled with the BRDY# of each write but write-backs, and of special cycles; if high, at each edge until it is low. As long, no store changes an exclusive or modified line | DS 5.20 |

### Other pins

| Rule | Source |
| --- | --- |
| While RESET is high BF2 to BF0, BRDYC# and FLUSH# are sampled; the last sample counts. They select the clock ratio, stronger drivers for A20 to A3, ADS#, HITM# and W/R#, and Tri-State Test mode | DS 7.1, 5.22, table 13 |
| Tri-State Test mode floats every output but VCC2DET and TDO until the next RESET | DS 11.2 |
| During RESET: address, AP, BE# and data float, the other outputs have the levels of DS table 25. HOLD, AHOLD and BOFF# work | DS 7.3, 5.5, 5.10, 5.26 |
| NMI and INIT are remembered at a rising edge, FLUSH# and SMI# at a falling one, until they are taken. INIT drops a pending NMI, not FLUSH# and SMI#. INTR, STPCLK#, IGNNE# and A20M# count by level | DS 5.22 to 5.44, 7.4 |
| A20M# clears bit 20 of each physical address before the caches are looked up; not for inquiries and write-backs | DS 5.1, 8.12 |

## Identification and reset

| Item | Model 6 | Model 7 | Source |
| --- | --- | --- | --- |
| EDX after reset, function 1 EAX | 056Xh | 057Xh | DS table 26, ID table 19 |
| Function 1 EDX | 008001BFh | 008001BFh | ID table 19 |
| Function 80000001h EAX, EDX | 066Xh, 008005BFh | 067Xh, 008005BFh | ID table 19 |
| Function 80000005h EBX, ECX, EDX | 02800140h, 20020220h, 20020220h | the same | ID table 19 |
| Name | "AMD-K6tm w/ multimedia extensions" | the same | ID table 19 |
| Test port ID | X0560003h | X0570003h | DS table 39, DS part for Model 7 |

INIT keeps the caches, x87, MMX, MSRs, and CR0.CD and NW, and drops a pending NMI (DS 7.4).

## Model 7

`MODEL` of `src/k6.sv` is 6 or 7. The core is the same (DS ch. 23).

| Rule | Source |
| --- | --- |
| EFER (C0000080h): bit 0, SCE, enables SYSCALL and SYSRET; the other bits read 0. STAR (C0000081h): 64 bits. Both are 0 after RESET, and INIT keeps them. In Model 6 they are exception 13 | DS 24.1, table 65 |
| SYSCALL (0F 05h): exception 6 if SCE is 0. ECX gets the next EIP, EIP gets STAR[31:0], IF and VM are cleared, CPL is 0. CS gets STAR[47:32], SS that plus 8; both are flat 4-Gbyte 32-bit segments, CS for code, SS writable. No checks, in any mode | SYS |
| SYSRET (0F 07h): exception 6 if SCE is 0, else 13 with error code 0 if CPL is not 0. EIP gets ECX, IF is set, CPL is 3. CS gets STAR[63:48] with a flat code segment, SS that plus 8 with RPL 3; the rest of SS stays | SYS, A114 |
| VCC2H/L# is a second output, low and never floated. Model 6 does not drive the pin | DS 26.2 |

## Self-test

The contract for `src/k6_bist.sv` and the test ports of the arrays.

| Rule | Source |
| --- | --- |
| It runs after each RESET, not after INIT. The core starts when it has ended, about 295,000 processor clocks later | DS 11.1 |
| It tests the arrays of both caches (data, tags, predecode bits) and both TLBs (tags and entries of 4-Kbyte pages). The bits that say what is valid are flip-flops that RESET clears, and are not tested | DS 11.1, A111 |
| EAX is 0 if all arrays are good. Else bit 0 to 6 name the array: code data, code tags, predecode, data, data tags, code TLB, data TLB | DS 11.1, A112 |
| Each array gets March C- twice, with all zeros and with a checkerboard | A113 |
| Pins work during the test: inquiries miss, HOLD and BOFF# are answered, and interrupt requests wait | A115 |

## Boundary scan

The contract for `src/k6_tap.sv`, `src/k6_bsr.sv` and the pads of `src/k6.sv`. `spec/bsr.txt` is DS table 38.

| Rule | Source |
| --- | --- |
| The TAP of IEEE 1149.1: TMS and TDI are sampled at the rising edge of TCK, TDO changes at the falling one. TRST#, RESET, or TMS high for five clocks reset it | DS 11.3 |
| IR has 5 bits and captures 00001. EXTEST 00000, SAMPLE/PRELOAD 00001, IDCODE 00010, HIGHZ 00011, every other code is BYPASS. IDCODE after reset | DS table 40 |
| Boundary-scan register of 281 bits, two for each output and bidirectional pin (value and enable, 1 drives), one for each input, and bit 0 reserved | DS table 38 |
| SAMPLE/PRELOAD takes the levels of all pins; EXTEST those of inputs and bidirectional pins. Update-DR loads the output register, which EXTEST drives onto the pins | DS 11.3 |
| Device identification: 0560h as part number (Model 7: 0570h), manufacturer 001h, bit 0 is 1. The version is the stepping | DS table 39, A116 |
| HIGHZ floats all outputs but VCC2DET, VCC2H/L# and TDO | DS 11.3 |
| TDO is driven only in Shift-DR and Shift-IR | IEEE 1149.1, A117 |

## Clock control

| Rule | Source |
| --- | --- |
| In Halt and Stop Grant the clock of the core stops. Bus unit, pins, time stamp counter and TAP go on | DS 12.1, 12.2 |
| It runs again for an inquiry, for RESET, in Halt for NMI, INIT, FLUSH#, SMI# and INTR with IF set, and in Stop Grant when STPCLK# is high | DS 12.1 to 12.3 |
| Stop Clock: CLK may stop in Stop Grant. The design is static; BF is not sampled again | DS 12.4 |

## Inherited x86 rules

The K5's specification lists the paging, mode-change and x87-error rules with
sources and tests ([section](../../../amd_k5/amd_k5/spec/spec.md#inherited-x86-rules)).
All of them apply. Each gets its test on the K6 in the milestone that builds the
part, before that milestone counts as done. What changes for the K6:

| Rule | Source |
| --- | --- |
| An MMX instruction with a pending x87 exception reports it first; EMMS and the x87 registers share their state | DS 9.3 |
| CR4 bit 7 is reserved | DS figure 19 |
| A code fetch miss writes back and invalidates the same line in the data cache; a data miss invalidates it in the code cache | DS 8.10 |

Where the K6 tests them. **c** marks cases of `design/i486_reference`, run by `tb/test_protect.py`; "levels" is the
comparison with QEMU in `tb/test_levels.py`, "segments" `tb/test_segments.py`, "rules" the directed part of `tb/test_core.py`.

| Rules | Test |
| --- | --- |
| Paging: present, supervisor, read-only, WP, 4-Mbyte pages, split accesses, A and D, TLB | rules, **c** `page.*`, levels |
| Tables, task state segment and inner stacks are accessed as supervisor | **c** `page.system-table-supervisor-*`, levels |
| Double fault and shutdown | segments, **c** `df.*`, levels |
| The new EIP against the new limit, before the change | segments, **c** `seg.*` |
| Return to an outer level: SS, and data segments that are cleared | levels, **c** `ret.*`, `xfer.*` |
| Gate to an inner level: SS and ESP, room, parameters | levels, segments, **c** `inner.*`, `xfer.*` |
| Privileged instructions, IOPL, permission map | levels, **c** `cpl3.*`, `iopl*` |
| Tasks: order of the checks, what is saved and loaded, link, busy, NT, TS, 16-bit segments, faults in both tasks | `tb/test_switch.py`, `tb/test_tasks.py` (QEMU), **c** `task.*` |
| V86 mode: entry, exit, handlers, permission map | the same, **c** `v86.*` |
| VME and PVI: each instruction with each IOPL, VIF, VIP, image and map bit | `tb/test_switch.py`, **c** `vme.*`, `pvi.*` |
| x87 errors, exception 7, environment formats, x87 stores to code | rules `ferr.*`, `mf.*`, `nm.*`, `env.*`, `smc.*` of `tb/test_pins.py`; `tb/test_x87.py`; **c** `x87.*` |
| Branch prediction: results, clocks, what empties the target cache, what a wrong branch discards | `tb/test_branch.py`, rules `branch.*` of `tb/test_pins.py`, the proofs of the target cache, store queue and scheduler |
| MMX: exceptions, errors, registers, tags and TOS, faults, stores to code | rules `mmx.*`, `ferr.*`, `smc.movq`, `smc.movd` of `tb/test_pins.py`; `tb/test_x87.py --mmx`; `tb/mmx.cpp` |

## Contradictions and assumptions

| No. | Question | Decision |
| --- | --- | --- |
| C1 | DS ch. 24 gives only Model 7 EFER, STAR, SYSCALL and SYSRET. BIOS p. 2 says that Models 6 and 7 have the same six MSRs and that STAR came with Model 8. ID table 19 leaves the SYSCALL bit (11) clear in both but sets bit 10 | Followed the data sheet, the only one that describes the part itself, and return the CPUID values as printed |
| C2 | OPT describes two multimedia pipes, DS one | One. OPT covers the K6-2 as well |
| C3 | ADC and SBB: short or long decode in DS table 10, vector in OPT table 6 | **Open.** Proposal: the data sheet, as for C1. It affects clocks, not results |
| C4 | Encodings misprinted in DS: JB (71h), LMSW (/4), FSTP to 80-bit memory (D9h), PACKSSWB from memory (64h), FDIVR and FSUBR register forms, MOVSD and MOVSW exchanged, MMX shifts by memory printed as register forms | The architectural encodings; found because two instructions shared one encoding, or by comparing with OPT |
| C5 | DS table 12 lists PSRAQ (0Fh E3h, and 0Fh 73h /4); OPT does not, and MMX has no such instruction | Invalid opcode |
| C6 | MOVD between MMX and integer registers: store and load operations in DS, meu in OPT for one direction | DS, through the emulation memory segment of PAT |
| C7 | DS table 10: shifts, ADC and SBB of 16 and 32 bits are "alu", which either unit could run. DS 2.6 gives shifts to unit X only and does not list ADC and SBB for unit Y; PAT runs flag-reading operations in X | Unit X |
| C8 | LEA: "load, alu" in both tables, but the store unit in DS 2.6 and OPT table 1 | One store unit operation |
| C9 | CMP register, imm8: long with "load, alu", as for memory | Long, one alu operation; there is nothing to load |
| C10 | x87 rows: FLDENV as short with two operations although it reads 28 bytes; FIST and FISTP with a load; FLD ST(i) and FLD1 with a load; FST ST(i) as a store | FLDENV is vector decoded; FIST converts, then stores; the register forms are one float operation |
| C11 | OPT table 4, clocks 7 to 11: two stores share stage 2 in clock 8, and LEA is in stage 1 in the clock in which its operand is computed. OPT ch. 3 allows neither | The text and the other rows: LEA ends one clock later than printed, and so does the MOV that needs it |
| C12 | SCH table B.43 does not bump an operation that waits for an address in stage 0; OPT table 4 (MOV EDI,EBX, clock 8) does | It is bumped if the address waits too |
| C13 | SCH writes the results of a group one by one, whatever instruction they belong to. That is safe if memory operations come first, as in the printed "load, store, alu" of POP to memory. POP ESP here adds first, so that the loaded value wins | A result waits until the later memory operations of the same instruction are finished. Groups from the ROM must be in a safe order |
| C14 | MEM keeps table walks away from the first-level cache, "because of the low probability of a hit". DS (LOCK#) flushes and invalidates the operand's line first | DS. Without that, a page table written by a program would stay unseen in the data cache |
| C15 | DS 8.7 names two contents of the CCR: the page of every line fill, and the page of the last fill for a read miss | Every fill of the data cache; code fills leave it |
| C16 | DS LOCK# lists all accesses to page tables as locked; MEM locks only the sequence that sets A or D | MEM |
| C17 | DS 6.3 guarantees an idle clock between any two cycles. In DS figure 44 the state Data-NA# Requested goes to Address at once | The figure: none after NA# |
| C18 | DS 6.3 and 6.6 name the flush acknowledge cycle before the write-backs, DS 5.22 after them and after the caches are empty | After them |
| C19 | DS figure 44 samples NA# in every clock of the state Data, DS 5.34 not in the first clock after the ADS# of a second cycle | DS 5.34. A board that respects either sees no difference |
| C20 | DS table 25 floats BE# during RESET, table 15 only by BOFF# and HLDA | Both |
| C23 | SCH resolves a branch in row 4 and discards what is younger when its group retires. Built that way, a wrong prediction costs about 6 clocks, but OPT table 12 and DS give 1 to 4 | OPT holds. A branch is resolved as soon as its flags are there, in any row, and what is younger is discarded at once: 2 to 4 clocks. Unless x87 operations would have to be taken back: then as SCH describes |
| C22 | PAT says the counter is decremented for a taken branch, and also that 2 and 3 predict taken | A taken branch counts up |
| C21 | In DS figure 44 the state Transition goes to Pipeline Address if NA# is sampled. DS 5.34 lets ADS# follow NA# one edge later at the earliest | At once if NA# came before the state Transition; else through Data-NA# Requested |
| C22 | FF70h and FF6Ch of the state map: LDT High and LDT Low in DS table 34, the reverse in GUIDE table 31, base and limit in the K5's | As in DS, the newer one |
| A1 | The PLL is outside the RTL, as in the K5 | |
| A2 | Encodings that PAT leaves out: x87 and MMX operations, BSWAP, source size of MOVZX and MOVSX | Own, marked in `src/k6_pkg.sv`. PAT prints one code for sign and zero extension |
| A3 | The contents of the microcode ROM are not published | Own microcode in the operation format of PAT |
| A4 | How a short operation gets a 32-bit displacement and immediate. PAT puts them in extra LIMM operations, which would make many instructions long that DS lists as short | They travel beside the operation, in the scheduler field that PAT names DestVal |
| A5 | A flag-reading instruction behind a single prefix | May use the second decoder; nothing precedes it in that clock |
| A6 | Two operations bound to unit X never change places in SCH. Then an older one that was sent back can wait for ever | They do if the waiting one is older |
| A7 | An operation that waits too long in stage 0 is sent back; SCH gives a 3-bit counter but not its start | 7 |
| A8 | A fault in front of a flag reader, special register write or branch of the same group | They hold no row any more; what they wait for may never come |
| A9 | Encodings of RISC86 that PAT leaves out or does not name | BSWAP 32h, extension register for double shifts and division 33h, DAA, DAS, AAA, AAS 34h to 37h; marked in `src/k6_pkg.sv` |
| A10 | POP to memory with a 32-bit address based on ESP, on a 16-bit stack that wraps at just this POP | Not handled: the address carries into bit 16 |
| A11 | Registers may already be written from row 4 for the group behind the one that retires | An interrupt has to stop these writes before it is taken between the groups (step 5) |
| A12 | Size of the TLBs for 4-Mbyte pages | Four entries each, replaced in turn |
| A13 | Which TLB entry of a set is replaced | The least recently used |
| A14 | A TLB entry that forbids the access | The tables are read again before a fault is raised, so that a right just granted counts |
| A15 | When a load that misses, or a walk for data, may go to the bus. The K6 has no registers that mark memory-mapped devices; only KEN# tells, after the read has begun | When nothing older can fault or branch any more and all older stores have left the queue. So no device is read by mistake, twice, or before an older write |
| A16 | A load that needs some bytes of a queued store and some from the cache | It waits until the store is in the cache |
| A17 | How a load that missed leaves the load unit | One place beside stage 2 holds it |
| A18 | SMC does not compare a group with its own stores. If an instruction changes the one that was decoded with it, the old one runs | As in SMC. A program must jump after such a change, as Intel requires |
| A19 | How the first bytes of a code line fill reach the decoders | The quadword that is waited for goes to the instruction buffer at once, predecoded without the bytes behind it; the others with the full line |
| A20 | LDST, the load of a read-modify-write | Checks the right to write and sets D, as PAT says, so a page fault there reports a write |
| A21 | Reserved bits 21:12 of a 4-Mbyte directory entry | Ignored |
| A22 | Another bus master takes a page away between the first and the locked read of its entry | The entry is written back unchanged, which ends the locked sequence; then the fault is raised |
| A23 | Fetching ahead into a page whose A bit is clear, behind a branch that turns out otherwise | The tables are walked and A is set, as if the page had been used. D is never set this way |
| A24 | Which cycles overlap | Reads and writes of memory, unless locked or caused by an inquiry. All others begin after an idle clock |
| A25 | NA# while two cycles are under way | It asks for the third. KEN# and WB/WT# sampled with it belong to the second cycle |
| A26 | An inquiry of a line that is being filled | HIT# falls. The data goes to those that wait for it; the line then stays out of the caches with INV = 1, and becomes shared with INV = 0 |
| A27 | An inquiry of a modified line that has left the cache but not reached the bus | As in the cache: HITM# falls, and the line is written before every other cycle |
| A28 | DS 5.20 tells what EWBE# delays, not what a write does that waits inside the processor | A store changes an exclusive or modified line only when no write to memory or I/O waits or runs any more. So writes leave in program order, as the BIOS guide says for K6 processors |
| A29 | How soon a write-back follows HITM# | Two clocks, as in DS figure 56 |
| A30 | Fetches ahead into the second line of a code sector | Asked for as soon as KEN# of the first line is known to be low, so that the two bursts can overlap (DS 8, "pipelined burst transaction") |
| A31 | Asynchronous inputs | Sampled at two edges in a row before they count |
| A32 | KEN# when a cycle starts again after BOFF# | The same as the first time, if it was sampled then. A board decides it by the address |
| A33 | How the sequencer finds the environment of an instruction again after a wrong branch, when the decoders have already gone on | Every group carries it |
| A34 | When a changed special register counts | Nothing enters the scheduler behind such an operation until it has executed. So mode, segments and DF need no other interlock |
| A35 | Self-modifying code hit by a store of a microcoded instruction | The rest of the instruction runs; then what follows is fetched again |
| A36 | Segment numbers and selection that SEQ leaves open: task state segment, LDT or GDT, supervisor accesses | As in the table above |
| A37 | How microcode reaches I/O space and special cycles | Through the emulation memory segment |
| A38 | What a segment load in real mode changes | Selector and base; limit and type stay, except that CS becomes a writable data segment. So large limits set in protected mode survive |
| A39 | What ENTER, PUSHA, a far CALL and the delivery of an interrupt leave behind when one of their later words faults | The registers do not change, so that the instruction can start again. Words below the stack pointer may have been written |
| A40 | CMPXCHG8B on the bus | Both halves leave the caches, then two locked reads and two locked writes of four bytes, one LOCK# sequence. DS does not show whether the K6 uses one quadword instead |
| A41 | EDX after RESET. DS table 26 gives 056Xh | X = 2 |
| A42 | A software interrupt beyond the limit of the IDT in real mode. Intel's INT pseudocode asks for exception 13, its older table of real mode exceptions for 8 | 13; if that entry is outside too 8, then shutdown |
| A43 | RF in the flags that a fault saves in protected mode. AMD's documents do not say | 1, as Intel describes it and as in the K5 (its A18). QEMU 8.2.2 saves 0 |
| A44 | No room on the stack of an inner level: the error code | 0, as in Intel's pseudocode of CALL and INT |
| A45 | How much of a 32-bit task state segment must exist for the stack of level n | Bytes 4 + 8n to 11 + 8n, that is the reserved half after SS too. QEMU asks for the same; Intel's later manuals ask for two bytes less |
| A46 | SP = 0 for the frame on a 16-bit stack of an inner level | Counts as 10000h. Otherwise the frame does not wrap |
| A47 | ESP after a change to a stack with 16 bits | The upper half keeps its old value |
| A48 | Bit EXT when an exception during the delivery of an exception is reported | 1, also if the first one was a fault of the program. INT n and the page fault code leave it alone |
| A49 | INT1 (F1h) and the DPL of its gate | Checked as for INT n |
| A50 | RPL of CS after a call gate to conforming code | The level that goes on, not the DPL. QEMU takes the DPL |
| A51 | LAR with 32 bits | Bits 8 to 15 and 20 to 23 of the descriptor, the others 0 |
| A52 | A read-modify-write that crosses a page, with a fault in both | The first page is reported, as a write |
| A53 | Null selectors with an RPL in DS, ES, FS and GS on a return to an outer level | They become 0: the setting is "not valid for the outer level" in Intel's 486 manual, RET. QEMU keeps them in FS and GS |
| A54 | A 16-bit task state segment loads only the lower halves | The upper halves of the general registers become FFFFh, as the 80386's trace oracle shows (`intel_80386dx`, A11); those of EFLAGS 0; FS and GS null. QEMU keeps them |
| A55 | NT after JMP to a task whose image has NT set | 0: PRM table 7-2 says "cleared". QEMU keeps the image's |
| A56 | A bad selector, a busy or a wrong segment behind a task gate | Exception 13 with the selector, as Intel's and AMD's later manuals say; the 486 manual says 10 |
| A57 | The old task state segment is too small to save in | Exception 10 with its selector, before anything changes. QEMU does not check |
| A58 | CR3 on a switch | Loaded only with paging on, and only from 32-bit segments |
| A59 | VIF and VIP | POPFD leaves them, IRETD at level 0 and a task switch load them |
| A60 | The redirection map | Needs a 32-bit task state segment with a limit of 67h or more; a byte beyond the limit is exception 13 with code 0. The table at address 0 is read as supervisor |
| A61 | Flags after INT n on the 8086 way | TF, RF and IF (IOPL 3) or VIF (below 3) are cleared; NT and AC stay |
| A62 | RF in the image that a task switch saves | 1 for faults, 0 for JMP, CALL, IRET and INT n |
| A63 | How an event enters the machine. The patents only say that the scheduler aborts at an instruction | Through the decoders, as an instruction without bytes. An event routine is not counted as an instruction |
| A64 | Precision of debug traps | While TF or a breakpoint is on, or an event waits for the end of an interrupt shadow, one instruction is in the scheduler at a time |
| A65 | Single step at the edges | TF at the start of an instruction decides: POPF and IRET that set it are not followed by a trap, those that clear it are. INT n, INT3 and INTO clear it without one. A task switch by JMP, CALL or IRET traps in the new task |
| A66 | A trap after MOV SS or POP SS | Waits for the next instruction like every event, and is then reported with that one's. An execution breakpoint on that next instruction is lost |
| A67 | Which accesses can meet a data breakpoint | Those of the program through ES to GS, and pushes for exceptions and interrupts; not descriptor tables, task state segments and page tables. The low bits of an address that LEN covers do not count. LEN = 10b counts as four bytes |
| A68 | Reserved bits of DR6 and DR7 | DR6 reads FFFF0FF0h and bits 15:13, 3:0. DR7 bits 15, 14, 12, 11 read 0, bit 10 reads 1 |
| A69 | Order of the checks of MOV DRn | Level (13), DR4 and DR5 with DE (6), GD (1) |
| A70 | STPCLK# during Halt. DS 12.1 does not list it among the inputs that are sampled there | It waits until Halt is left |
| A71 | The selector of CS in SMM after the base was moved | Bits 19:4 of the base; 3000h by default |
| A72 | Formats in the state map that DS leaves open | FFC0h, "LDTR Base", holds the selector of LDTR. Attributes as in the K5's map: 12 bits, G D 0 0 P DPL S type; the limit counts in pages if G is set. LDT High and Low are the halves of a descriptor. Bit AVL is not kept |
| A73 | The privilege level after RSM | DPL of SS, which is 3 in V86 mode |
| A74 | The I/O restart slot after an entry that was not caused by an I/O instruction ("undefined results") | Ignored: bit 1 of the trap dword has to be set too |
| A75 | The state map and the caches | Written and read like other memory. A system whose memory of SMM overlaps other memory has to flush, as the K5's manual says |
| A76 | Reserved bits of model-specific registers | Ignored by WRMSR, read as 0. WHCR bit 8 is kept and does nothing |
| A77 | CPUID functions that do not exist | All four registers are 0. Reserved registers too |
| A78 | INIT and the debug registers | All as after RESET |
| A79 | FLUSH# and STPCLK# in shutdown | They wait |
| A80 | The return address of an NMI that ends a shutdown | The instruction whose exception could not be delivered |
| A81 | A fault during the delivery of an external interrupt | Reported itself, with bit EXT; in real mode as exception 8 |
| A82 | MOV SS that follows MOV SS | Each holds events back; a program made of nothing else is never interrupted |
| A83 | How SMI# meets the I/O instruction it belongs to | The I/O instruction ends when its cycle has ended, and nothing behind it starts before. SMI# sampled three clocks before BRDY# is then known |
| A84 | SMI# after STI that sets IF | Waits for one instruction like INTR. Otherwise it could come between STI and HLT, and an INTR that arrives in SMM would be served before HLT, which then waits for the next one |
| A85 | Code fetches at a change of SMIACT#, and in Halt and stop grant | None start from the moment the instructions before are complete until the new state holds, so no line comes from the wrong memory |
| A86 | The D bit of the first page when a write goes over two pages and the second one faults | Set, as the walk for the first page is done by then. No byte is written |
| A87 | How the FPU takes back operations | As above: old values in a window of eight entries |
| A88 | Tiny before or after rounding | After rounding, as Intel's x87 units since the 8087; checked against the host |
| A89 | Clocks and algorithms of everything but the common operations. AMD's documents give none for the K6 | Own: two quotient or root bits per clock, so that precision control shortens FDIV and FSQRT; polynomials and small tables for the transcendental functions |
| A90 | The pi of the argument reduction | 66 bits, as Intel documents for its units. So all results can be compared with the host |
| A91 | When an instruction behind one that may raise an unmasked exception is complete | As in the table: precise, and without cost if all exceptions are masked |
| A92 | A page fault or limit violation of an operand while an x87 exception waits | The x87 exception is reported, not the fault. The operand is not read before |
| A93 | x87 encodings that DS table 11 does not list, such as DC D0h or DF E1h, which other processors run as aliases | Exception 6. Not FENI, FDISI and FSETPM (DB E0h, E1h, E4h): Intel's manuals have later processors ignore them, and real software runs FSETPM |
| A94 | Reserved words of the environment, and the opcode in the 16-bit format of protected mode, which has no room for it | Written as FFFFh in the 32-bit formats, ignored when loaded. The 16-bit format leaves the opcode 0 after a load |
| A95 | Exception 17 for the registers in the images of FNSAVE and FRSTOR | Only the environment in front of them is checked; the registers have ten bytes each and cannot all be aligned |
| A96 | How an x87 instruction without predecode bits runs. OPT says vector decoded, DS table 11 has no ROM entry for most | One clock for its own operations as a group, then one group of the ROM that ends it |
| A97 | PE of a transcendental function whose result is exact, such as FYL2X of a power of two | Set, as on the host, and so is UE if the result is tiny |
| A98 | F2XM1 outside of -1 to 1, FYL2XP1 outside of its range, which the manuals leave undefined | F2XM1 leaves the operand as it is; FYL2XP1 computes. Not compared |

| A99 | Latency of MMX multiplications, which DS table 1 gives as 1 to 2 clocks and OPT as 2 | 2, pipelined, as OPT says. OPT table 5 cannot be reproduced clock by clock: it runs MMX operations in both register units (C2) |
| A100 | How a MOVD between MMX and integer registers passes emulation memory | The first operation puts its 32 bits into scratch register T2, the second takes them from there. The decoders mark both with segment number 15 |
| A101 | How MMX and x87 instructions, which share registers, overlap in the pipeline. Not documented | They do not: an MMX instruction waits in the decoder until all x87 operations are computed, an x87 instruction, EMMS included, until no MMX operation is in the scheduler |
| A102 | 66h, F2h and F3h in front of an MMX instruction, which the manuals reserve | Ignored |

| A103 | Which branches enter the history. PAT says "branch executions" | The conditional ones that the short and long decoders take. CALL, JMP and RET do not |
| A104 | Far CALL and RET, interrupts and IRET, and the return stack | They do not touch it |
| A105 | How a near RET finds that the return stack was wrong | A compare in the ROM, then a ROM branch, which costs nothing if the prediction holds |
| A106 | Which bytes an entry of the target cache gets | Those of the first fetch at the target, up to 16 and to the end of the 32-byte line |
| A107 | When the target cache forgets, beyond what PAT lists | Also at changes of A20M# and user level. An entry holds the physical address bits 19:5 of its line, as the instruction buffer does |
| A108 | Prediction of microcoded conditional branches | None beyond the ROM's |
| A109 | Which address bits index the history table and the target cache. PAT says the decode PC | Bits 3:0 and 4:1 of the address behind the branch |
| A110 | The counters after RESET | They are not reset. Whatever they hold only changes clocks |

| A111 | What the self-test covers of each array | Data, tags and predecode bits in RAM; not the valid, state and replacement bits |
| A112 | Value of EAX after a failed self-test. DS only says not 0 | One bit for each array |
| A113 | Algorithm of the self-test | March C- with two backgrounds, then the core waits until 295,000 clocks have passed |
| A114 | RPL of CS after SYSRET; SYS only names that of SS | 3 |
| A115 | Pins during the self-test | As in Halt; requests are taken afterwards |
| A116 | Version field of the device identification | 2 for Model 6, as in CPUID; 0 for Model 7 |
| A117 | TDO in Tri-State Test mode. DS: "never floated" | Driven while data is shifted, as IEEE 1149.1 asks; else floating |
| A118 | When the clock of the core stops | 16 clocks after the microcode waits and nothing is under way |
| A119 | An undefined opcode extension (8Fh, C6h, C7h) in an instruction that runs past the code limit: exception 6 or 13 | 13, the length is looked at first |
| A120 | F6h and F7h with extension 1. AMD's table has only extension 0 | TEST, too, as x86 processors commonly do it. Unicorn and QEMU have exception 6 |

## Not modelled

Analog behaviour, errata, and equality with silicon in anything the documents do
not state.
