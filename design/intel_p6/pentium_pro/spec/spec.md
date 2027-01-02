# Intel Pentium Pro contract

## Sources

Short names used here, in the RTL and in the tests:

- **V1**: Intel, *Pentium Pro Family Developer's Manual, Volume 1: Specifications*, 242690-001, January 1996.
  [PDF](https://kib.kiev.ua/x86docs/Intel/PentiumPro/242690-001.pdf)
- **V2**: *Volume 2: Programmer's Reference Manual*, 242691-001.
  [PDF](https://kib.kiev.ua/x86docs/Intel/PentiumPro/242691-001.pdf)
- **V3**: *Volume 3: Operating System Writer's Guide*, 242692-001, December 1995.
  [PDF](https://kib.kiev.ua/x86docs/Intel/PentiumPro/242692-001.pdf)
- **OPT**: Intel, *Intel Architecture Optimization Manual*, 242816-003, 1997.
  [PDF](https://www.cl.cam.ac.uk/teaching/2006/CompArch/documents/all/processors/ia32/intel-opt.pdf)
- **MPR**: *Microprocessor Report* 9-2, 16 February 1995, "Intel's P6 Uses Decoupled Superscalar Design".
  [PDF](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/090202.pdf)
- **FOG**: A. Fog, *The microarchitecture of Intel, AMD and VIA CPUs*, chapters 3.3 and 6: measurements, not
  a manufacturer's document. [PDF](https://www.agner.org/optimize/microarchitecture.pdf)

Where they disagree, Intel's manuals win over MPR and FOG. FOG supplies measured behaviour that Intel does not describe.

## Chip boundary

The package holds two dies: the processor and its L2 cache (V2 table 2-1). The RTL models both.
The synthesizable `p6_chip` contains the core, L2 and transaction bus. Parameter
`L2_KB` is 256 (default) or 512. The 150 MHz part has a 60 MHz bus. The current
handshake interface uses the core clock throughout.

### Physical configurations and identification

The default represents a 150 MHz, 256 KiB Socket 8 Pentium Pro.
V1 chapter 15 specifies the modified staggered 387-pin ceramic PGA.
V1 tables 11-4 and 11-5 give a nominal VccP of 3.1 V for this part
and 3.3 V for other listed parts. The 512 KiB option models the cache
organization documented for the 166 and 200 MHz parts. V1 marks their
power figures preliminary. Selecting the larger cache does not retime
the watchdog, instantiate voltage rails or select a different speed bin.

The family 6, model 1, stepping 7 signature is the selected software
identity. It is not an assertion that every listed speed and cache
combination shipped with that stepping. CPUID leaf 2 returns
EAX=03020101h, EBX=ECX=0 and EDX=06040A42h for 256 KiB. For 512 KiB,
EDX=06040A43h. V2 table 11-10 and the example on pp. 11-77 to 11-78
define the descriptor bytes. The high three EDX bytes describe the L1
instruction cache, large-page data TLB and L1 data cache respectively.

### Reset and I/O

The package starts in real mode at F000:FFF0 with a hidden CS base of
FFFF0000h (V3 table 8-1). EDX matches CPUID.1, EAX indicates a successful
self-test and CR0 reads 60000010h. CR0.CD forces uncached accesses. CR0.NW is
register state only. The test bench can separately inject a program state
directly into `p6_core` for lockstep testing.

IN and OUT accept an immediate port number or DX. On `io_v && io_ready` the
device accepts one transfer of 1, 2 or 4 bytes (`io_size` is log2 of bytes).
An input updates only the selected low bytes of EAX. After draining older
stores, the sequencer checks the permission bitmap in the 32-bit TSS when
CPL exceeds IOPL or the processor is in virtual-8086 mode. A missing or
denied permission raises #GP before the device sees a request. INS and OUTS reuse the same
permission check and perform one transfer per sequencer invocation. INS uses
ES:DI or ES:EDI. OUTS uses the selected source segment. A completed transfer
updates the index according to DF and decrements the repeat count when present.
Each remaining iteration restarts at the same EIP. INS checks the segment
before accessing the port. A paging fault on the destination can occur after
the port read.

## Pipeline

Twelve stages, one clock each (V1 2.1, OPT fig. 2-3 to 2-5, MPR fig. 3):

| Clock | Stage (OPT) | Work | Register at its end |
|---|---|---|---|
| 1 | BTB0 | Next address, to the branch target buffer | `p6_fetch` `la1` |
| 2 | BTB1, IFU0 | Answer of the buffer; translation of the address | `m2` |
| 3 | IFU1 | 16 aligned bytes from the instruction cache | `c` |
| 4 | IFU2 | Lengths of three instructions, packets on any boundary | `ld` |
| 5 | ID0 | Fields of the instructions, to their decoders | `p6_front` `iq` |
| 6 | ID1 | Decoders and microcode | `uq` |
| 7 | RAT | Renaming, allocation; branches unknown to the buffer go to BTB0 | `p6_rat` `s_*` |
| 8 | ROB Rd | Operands from the reorder buffer and the register file | `p6_rs` `rs` |
| 9 | RS | Wake-up and selection | input of the ports |
| 10 | Port | Execution; results on the bypass, a misprediction goes to BTB0 | `p6_rob` `w` |
| 11 | ROB wb | Results into the reorder buffer | `rob` |
| 12 | RRF | Retirement | `rrf` |

OPT fig. 2-3 has 13 boxes with one port, while V1 and MPR count 12 stages. MPR fig. 3 gives six clocks to the seven boxes from BTB0 to ID1, so
two of them share a clock. ASSUMPTION P17: BTB1 and IFU0 do. Three published penalties then come out right:

| Fetching restarts from | Clock | Lost clocks of fetching | OPT 2.2.3 |
|---|---|---|---|
| Target buffer, taken branch | 2 | 1 | "one lost cycle" |
| Decoders, branch not in the buffer | 7 | 6 | "approximately six" |
| Port 1, misprediction | 10 | 9 | "at least nine" |

Stage IFU2 finds a length at each of the 16 bytes at once and then links the real starts. It has one clock, because the
start of the next packet depends on it. An instruction with several prefixes loses one clock for each prefix after the first (FOG 6.3).

A load takes stages 10 to 12 for address, cache and data, and writes back after that (MPR fig. 3).

## What makes it fast

Each row is a requirement on the RTL. "Off" is the parameter that disables the
feature, so that its effect can be measured on the same program.

| Feature | Contract | Source | Off |
|---|---|---|---|
| Pipeline | Twelve short stages; the results of stage 10 go straight to stage 9, so dependent operations follow each other in consecutive clocks | V1 2.1, OPT fig. 2-3 | |
| Fetch | 16 aligned bytes per clock into a double buffer | OPT fig. 2-4, FOG 6.2 | |
| Decode | Three decoders, 4-1-1 micro-ops; D1 and D2 take one-micro-op instructions of up to 7 bytes; longer sequences come from microcode through D0 | OPT 2.2 | `DECODERS=1` |
| Branch prediction | 512-entry BTB, 16 ways, 4-bit local history per branch, two-level adaptive; return stack of 16 entries; static rule in the decoder on a BTB miss | OPT 2.2.3, 3.2.2, FOG 3.3 | `BP=0` |
| Renaming | Register alias table, 3 micro-ops per clock; flags and x87 registers are renamed too; FXCH only changes the table | OPT 2.2, FOG 6.4 | |
| Reorder buffer | 40 entries, 3 retire per clock; values live in the buffer until retirement copies them to the register file | OPT fig. 2-5, MPR | `ROB_N` |
| Reservation station | One pool of 20 micro-ops, oldest ready first per port | MPR, FOG 6.6 | `INORDER=1` |
| Ports | 0: ALU, shift, LEA, multiply, divide, x87. 1: ALU, jump. 2: load. 3: store address. 4: store data | OPT table 2-1 | |
| Memory order | Loads run speculatively and pass loads and buffered stores; stores commit in program order; a store forwards to a later load | V3 7.2, OPT 2.2.4 | `FORWARD=0` |
| L1 caches | 8 KB instruction, 4-way; 8 KB data, 2-way, write-back, one load and one store per clock in different banks | V2 table 2-1, OPT 2.2.1 | |
| Non-blocking data cache | Hits go on under up to four outstanding line misses | MPR | `MSHR=1` |
| L2 cache | 256 KB, 4-way, 32-byte lines, own 64-bit bus at the full core clock | V2 table 2-1 | `L2_KB=0` |
| External bus | Transactions in overlapping phases, up to four outstanding per processor | V1 1.2.2, 3.3 | `IOQ=1` |

### Latencies (OPT table 2-1)

| Operation | Latency | A new one every |
|---|---|---|
| ALU, LEA, shift | 1 | 1 |
| Integer multiply | 4 | 1 |
| FADD | 3 | 1 |
| FMUL | 5 | 2; never in the clock after another FMUL |
| FDIV single, double, extended | 17, 36, 56 | not pipelined |
| Load, cache hit | 3 | 1 |
| Store data | 1 | 1 |

| Event | Clocks | Source |
|---|---|---|
| Correctly predicted taken branch | about 1 lost fetch clock | OPT 2.2.3 |
| BTB miss, static rule right | 5 to 6 | OPT 2.2.3.1 |
| Mispredicted branch | at least 9, typically 10 to 15 | OPT 2.2.3 |
| Reading a register whose newer part has not retired | waits for retirement | FOG 6.8 |
| More than two register-file reads in one group of three | 1 per two more | OPT fig. 2-4, FOG 6.5 |

## Paging

`p6_mmu` with the TLBs of `p6_tlb`: 4 KB pages, 4 MB pages (CR4.PSE), PAE with 2 MB pages and 36-bit physical
addresses, global pages, CR0.WP, the user and supervisor levels (V3 chapter 3).

| TLB | 4 KB pages | Large pages | Source |
|---|---|---|---|
| Instruction | 64 entries, 4-way | 4 entries, 4-way | V3 table 11-1 |
| Data | 64 entries, 4-way | 8 entries, 4-way | V3 table 11-1 |

One walker serves the three requesters and reads and marks the tables through the data cache. Entries are
marked with a compare: if the entry has changed since it was read, it is read again.

Nothing speculative faults or dirties a page. A walk reports a fault or sets a dirty bit only for the oldest
micro-op (for fetching: an empty machine) with no retired store waiting. That request walks the tables anew, so a
store to the tables just before it is seen without a serializing instruction. A TLB hit without the permission
counts as a miss. Accessed bits are set by speculative walks too.

`p6_sys` holds CR0, CR3 and CR4 and drives the flushes.

## Exceptions and system instructions

With CR0.PE, `p6_sys` delivers exceptions and software interrupts through 32-bit interrupt and trap gates and
executes IRETD, MOV to and from CR0, CR2, CR3 and CR4, LGDT, LIDT, SGDT, SIDT, LLDT, LTR, SLDT, STR, SMSW, LMSW, INVLPG, CLI and STI (V3 chapters 2 to 6).
The 32-bit flat test mode with CR0.PE clear stops on exceptions. Real mode uses the vector table.
The protected-mode sequencer handles

- gate and code descriptor checks, then the destination stack on a privilege change, before checking the target offset.
  TR selects SP and SS at 2 + 4 × DPL for a 16-bit TSS or ESP and SS at 4 + 8 × DPL for a 32-bit TSS.
  A short record raises #TS with the TR selector. An outer return checks SS before the offset and reports
  a missing stack segment as #NP for IRET or #SS for RETF (V2, CALL, INT, IRET and RET);
- the accessed bits of the descriptors it loads and the busy bit of the TSS;
- RF in the pushed EFLAGS of a fault;
- double fault, and shutdown (the core stops with vector 8) for a fault while delivering it;
- the privilege checks of the system instructions.

It is a state machine that takes over when the oldest micro-op faults or is a system instruction, not microcode
(ASSUMPTION P21). Its clock counts do not follow the P6.

The core takes INTR between instructions with IF set. It captures NMI
on the rising edge and blocks further NMIs until IRET. For legacy INTR
and APIC ExtINT the package holds `inta` until `inta_ready` and samples
`intr_vec` only on that transfer. Tie `inta_ready` high for a controller
that responds immediately. Deasserting INTR after acceptance does not
cancel the acknowledge. A local APIC vector needs no external transfer. `p6_ooo` stops retirement at the next instruction boundary,
also between the iterations of a repeated string instruction, and `p6_sys` delivers from there. STI holds
interrupts off for one instruction. HLT waits for one.

## Segment registers

MOV and PUSH of a segment register are microcode: a load restarts fetching, so the decoders always see the current
selectors. MOV to and POP of a segment register, LDS, LES, LSS, LFS, LGS, far JMP, CALL and RET go through
`p6_sys`, with or without CR0.PE. In protected mode they check the descriptor (type, privilege, presence), set its
accessed bit and keep its base; an outward RET or IRET makes the data segments null that the outer level may not
use. MOV SS and POP SS hold interrupts off for one instruction. LLDT loads the LDT cache. Call gates can switch stacks and copy parameters.
IRETD can restore a virtual-8086 frame.
An interrupt leaving virtual-8086 mode saves the four additional selectors.

Every load and store address is checked against the limit and the rights of its segment: expand-up and expand-down,
null, read-only and execute-only. A violation raises #GP(0), or #SS(0) through SS. The check is made beside the
address addition and replaces the translation. The translator checks the fetched instruction span. Near taken branches check CS on port 1.
With a bounded CS, retirement waits for the target check before committing related effects.
System operands and stack transfers use segment checks in the sequencer.

## Code writes and monitoring

The memory order buffer tracks fetched physical pages in a conservative hash.
A matching store triggers replay at the following instruction boundary. Senior writes
block conflicting fetches. The integrated test uses L2 ownership invalidation.
The no-L2 timing harness does not provide the same coherence guarantee.

CPUID identifies family 6 model 1 stepping 7. RDTSC and RDMSR/WRMSR access the timestamp
counter. Two 40-bit counters support RDPMC and the following events from V3 table B-1.
PerfEvtSel0.EN enables both counters. Each selector has its own OS and USR filters,
edge detection, counter mask, inversion and local APIC overflow interrupt enable.

| Event (hex) | Source in this implementation |
|---|---|
| 06 | Explicit segment loads at segment commit |
| 79 | Clocks outside the halt state |
| A2, D2 | Rename blocked by resource pressure or a partial register dependency, respectively |
| C0, C2 | Instructions and micro-ops retired by the ROB |
| C4, C5 | Retired branches and mispredicted retired branches |
| C6, C7 | Clocks with IF clear, and the subset with a pending maskable interrupt |
| C8 | Accepted hardware interrupts including NMI |
| C9, CA | Taken branches retired and the subset that were mispredicted |
| D0 | Instructions accepted by the decoders, once per instruction even for multi-line microcode |
| E0, E2 | Decoded branches and the subset with no known BTB entry |
| E4, E6 | Taken predictions on non-branches and decode redirects |

Decode events include speculative work. Stall events use the first blocked micro-op
in the rename group. Retirement events may omit sequenced system operations.
These counts reflect this pipeline. Exact timing against Pentium Pro silicon is unverified.
Unimplemented event numbers count zero occurrences.

## x87

In the core: loads of 32 and 64 bit reals and 16, 32 and 64 bit integers, stores of the same (integer stores also
popping), FLD and FST of registers, FXCH, FLD1, FLDZ, add, subtract, multiply and divide in all register forms and with
real and integer memory operands, FCHS, FABS, FSQRT, FRNDINT, FCOM, FCOMP, FCOMPP, FUCOM, FUCOMP, FUCOMPP, FCOMI, FCOMIP,
FUCOMI, FUCOMIP, FCMOVcc, FTST, FXAM, 80 bit loads and stores (as two accesses), FNSTSW, FLDCW, FNSTCW, FNINIT, FNCLEX,
FFREE, FINCSTP, FDECSTP, FNSTENV, FLDENV, FNSAVE, FRSTOR. All run through port 0 and `p6_fpx`.

The decoders keep the register stack (TOP, the register behind each slot, the empty slots) as they keep the direction
flag, and every micro-op carries it, so a misprediction or fault restores it. FXCH only changes that table. The
registers are numbers 16 to 23 of the engine. The status flags are gathered at retirement.

FCOMI clears OF, SF and AF, as the Intel processor of the test machine does.

The sequencer saves and restores instruction and operand pointers, selectors and the last opcode.
CR0.EM and TS gate x87 execution. WAIT also checks MP. Unmasked exceptions set pending
status at retirement. Invalid operation, denormal operand and divide by zero
suppress destination writes and stack changes. For an unmasked overflow or
underflow the arithmetic unit delivers a rounded register result with the
biased exponent adjusted by −24576 or +24576 respectively. FST and FSTP
to single or double memory suppress the store and pop on an unmasked
range exception. An unmasked precision exception completes the rounded
operation, including stores and pops. Waiting instructions in later slots
of the retirement group see the pending exception.
With NE set a waiting operation
raises #MF. With NE clear the core asserts FERR# and waits for external service.
The active-low package input IGNNE# releases the waiting operation only
with NE clear (V3, CR0.NE). Tie it high without an external controller.
The pending status and FERR# remain until software clears the error.
Multiple simultaneous exception flags and the serial assists need further validation.

FBLD and FBSTP use packed decimal conversion on port 0. D9 constants and transcendental
operations use `p6_math` after draining the ROB. The sequencer transfers the stack
to the Pentium arithmetic unit and writes the physical slots back through the P6
map. These transfer cycles and the extra arithmetic hardware need measurement.

## Second-level cache

`p6_l2`: 256 KB, 4-way, 32-byte lines, unified, between the first-level caches and the bus unit. Misses are kept in five
records (four for the data cache, one for instructions), so hits and further misses go on. A line from the bus is passed
up as it arrives. Hits follow each other, four clocks for a line. A separate unit writes evicted lines into the array
while reads go on. Modified victims wait in a one-line write-back buffer, which snoops see; the line is not read from
memory before it has been written.

It does not include the data cache, so every bus snoop is passed on to it. It does include the instruction cache for
invalidation: an instruction fetch first snoops the data cache for newer data, and a data request that wants to own a
line the instruction cache has, or the eviction of such a line, invalidates it there. A snoop that takes the data of a
pending eviction cancels the eviction.

## Last branch recording

DEBUGCTLMSR (1D9h) implements LBR and BTF (V3 10.4). A retiring taken branch
writes the instruction and target offsets to 1DBh and 1DCh. A non-debug
exception or interrupt copies that pair to 1DDh and 1DEh before recording the
interrupted instruction and handler. Debug entry preserves the pairs and clears
both controls. BTF with TF steps on control transfers. Trace messages and the
performance monitoring pins remain open.

## Bus transactions

With `tb_core.BUS=1`, `p6_bus` sits below L2. A granted address starts a read
or a writeback. Up to four transactions occupy the queue (one with `IOQ=1`).
Before bus arbitration, an eligible instruction fetch can lose one L2
lookup to data or eviction. It then wins the next eligible lookup after
snoops. A fetch needs a free instruction miss slot and no outstanding
fill of its line. If an eviction holds a newer copy, the instruction
lookup probes L1 before using the L2 data.

A separate bit gives an eligible instruction miss priority after one
data miss enters the bus ahead of it. A stalled bus consumes no turn.
The L2 excludes a line still pending in its writeback buffer. The bus
also blocks reads of a victim it has already accepted. These priorities
are model choices. Exact silicon arbitration remains unverified.

The five miss tags rotate in two independent round-robin orders. One
selects queued reads after any waiting writeback address. The other
returns available credits to deferred reads that failed and need reissue.
Selecting an address advances the first order even if grant is delayed.
Reacquiring a credit advances only the second. A continuously waiting
tag can lose at most four eligible selections in either order. This is
a model arbitration policy. Exact Pentium Pro priority is unverified.

Miss identifiers are retained across retries. A deferred response releases
the queue entry while reserving its L2 identifier for the later reply.
Four 64-bit beats return in critical-word-first XOR order. The snoop port
waits for the L2 reply and sends a modified line over the same output as
writebacks. While the bus owns a dirty victim, reads of that address and
incoming snoops wait for the final beat.

The interface represents phases with core-clock handshakes. A read response
of 0 carries data, 1 requests a retry, 2 defers and 3 reports a hard error
before any data beat. A hard error records the original physical address
and request type in the machine-check unit. The bus discards the failed
response and reissues the line to let the outstanding cache fill drain.
A deferred request must reacquire queue credit before reissue. This drain
policy assumes that a subsequent request can succeed. It does not promise
architectural recovery from a hard error.

The package uses separate handshakes for interrupt acknowledge and for
non-WB transfers. Pin encoding, bus clock ratios, ECC and parity remain
open. The direct line bench remains the default for comparison.

## Task switches

The system unit accepts far CALL and JMP to an available TSS or task gate,
interrupts and exceptions through IDT task gates, and IRET with NT set
(V3 chapter 6). It reads the incoming 16-bit or 32-bit TSS before saving
the outgoing state. CALL and interrupt delivery write a backlink, set NT
and retain the caller's busy bit. JMP and nested IRET release the old TSS.
The new task owns faults during segment reload. A switch sets CR0.TS,
clears local breakpoint enables, and reloads CR3 for a paged 32-bit task.
The TSS trap bit requests #DB before the first instruction.

With paging enabled the sequencer translates the outgoing TSS, backlink
and busy-bit writes under the old CR3 before issuing any of them. The
probe uses the same order and byte boundaries as the save pass. A page
fault leaves TR, the save area, backlink and descriptors unchanged so
the handler can repair the mapping and retry. Page-table accessed and
dirty bits can change during this check. This assumes stable mappings
and distinct task and page-table storage. Simultaneous selector faults
need further testing.

## Real mode and POPF

With CR0.PE clear and a 16-bit code segment, interrupts and exceptions go through the vector table (IDTR, at reset
0 with limit FFFFh in the package and 3FFh in the real-mode lockstep bench): FLAGS, CS and IP are pushed, IF and TF cleared. IRET returns, with either operand size. POPF
loads the flags the privilege level may change.

### Virtual interrupts

CR4.VME enables the TSS redirection bitmap for INT n from VM86. A clear bit
routes to the guest vector table at linear zero. A set bit selects protected
delivery at IOPL 3 or #GP at lower IOPL. In low-IOPL VM86 the 16-bit forms
of PUSHF, POPF and IRET use VIF for the interrupt enable state. CR4.PVI also
enables virtual CLI and STI at CPL 3 in protected mode. Enabling virtual
interrupts with VIP set faults before updating flags or the stack pointer.

## Debug exceptions

TF requests a trap at the actual successor of the stepped instruction. DR0–DR3
select linear addresses, DR6 records causes and DR7 enables breakpoints.
CR4.DE disables DR4/5 aliases. DR7.GD faults before a debug-register transfer.
Execution breakpoints compare at the ROB head. A fault saves RF so IRETD can
resume for one instruction. Load and store address micro-ops record byte-range
matches by ROB tag and only retiring accesses contribute to a data trap.
When breakpoints are enabled retirement is restricted to one instruction per
clock. CR4.DE enables I/O breakpoints on completed IN and OUT operations.
Data accesses internal to the sequencer remain open.

## Architecture beyond the Pentium

- CMOVcc, FCMOVcc, FCOMI, FCOMIP, FUCOMI, FUCOMIP, RDPMC, UD2 (V2 2.1)
- CR4.PAE with 36-bit physical addresses and 2 MB pages, CR4.PGE, CR4.PCE (V3 3.8)
- MTRRs: 88 fixed ranges, eight variable ranges, MTRRcap = 508h (V3 11.11)
- Memory types UC, WC, WT, WP and WB (V3 11.3)
- Machine check architecture with five banks (V3 chapter 16)
- Local APIC, also through APICBASE (V3 7.4)
- Two performance counters, last-branch and last-exception registers (V3 chapter 10, appendix B)
- CPUID leaves 0 to 2; family 6, model 1 (V2 11-73 to 11-77)

Not present: MMX, SYSENTER, FXSAVE and SSE. These belong to later members.

## Memory ordering (V3 7.2)

1. Loads may run speculatively and in any order.
2. Loads may pass buffered stores, with the result of program order.
3. Stores become visible in program order. No store is speculative.
4. Loads do not pass I/O, locked or serializing instructions. A fault-marked
   portless micro-op ends the rename group. Allocation waits for the ROB
   clear, including when an older branch cancels the system operation.
   This protects data accesses from speculative use of old MSR settings.
5. Another agent sees processor ordering. A snoop or eviction that hits a completed but unretired load replays that load.

## Assumption ledger

The RTL marks each with `ASSUMPTION Pn`.

| No. | Behaviour | Basis |
|---|---|---|
| P1 | Load buffer of 16 and store buffer of 12 entries | Published descriptions of the P6 name these sizes; the manuals above do not. FOG 6.6 speaks of four write buffers, taken here as the fill buffers |
| P2 | Pattern table of 16 two-bit counters per BTB set | Sources give the 4-bit history but not how the tables are shared |
| P3 | History is updated at prediction and repaired after a misprediction | Needed for the behaviour of short loops in FOG 3.3 |
| P4 | Each branch carries the return stack position and top entry, and both are put back after a misprediction | The 16 entries are from FOG 3. How the P6 repairs the stack is not published; with the position alone, a call on a wrong path destroys the return address |
| P5 | BTB replacement is round robin | Not published |
| P6 | The micro-op encoding and the microcode are my own. D0 delivers the first line of a sequence at once and one line per clock after it, and D1 and D2 wait until it ends | Intel never published them. Micro-op counts follow OPT appendix C |
| P7 | A load that meets an older store with an unknown address, unfinished data or a partial overlap waits in the load buffer and is dispatched again. It never runs ahead of an unknown store address | FOG 6.6 (about 3 clocks) and 6.9. Guessing past unknown store addresses came with later cores |
| P8 | Data cache banks are the four quadwords of a line. A store waits for a load in the same bank | OPT 2.2.1 names banks, not their number |
| P9 | Overlap of loads and stores is decided on address bits 11-0, so equal offsets in different pages delay a load | FOG 6.9, "bogus" stall |
| P10 | SHLD and SHRD of 16 bits with a count above 16 continue with the destination; the manual leaves the result undefined | V2 |
| P11 | BSF and BSR of zero leave the destination unchanged, as the x86 processor used for the vectors does; the manual leaves it undefined | V2, tb/alu_vectors.c |
| P12 | MUL and IMUL set SF and PF from the lower half and clear ZF and AF; the manual leaves them undefined | V2 |
| P13 | A page fault in the middle of POPA leaves the registers already read changed. ESP is written last, so POPA can be repeated | V2 does not describe the partial state |
| P14 | The fetch buffer holds the two 16-byte chunks of the P6 and one more; a chunk that finds no place waits in IFU1 | OPT fig. 2-4 names a double buffer; the chunk on the way needs a place |
| P15 | 0F 18 to 0F 1F are NOPs with ModR/M, among them the long NOP 0F 1F /0 | V2 of 1996 omits them; later Intel manuals give the long NOP for family 6 |
| P17 | BTB1 and IFU0 share a clock | See Pipeline |
| P18 | TLB replacement is round robin | Not published |
| P19 | A PDPTE register is loaded at its first use after CR3 was written | V3 3.8 loads all four with CR3; to change with MOV CR3 |
| P20 | An integer read-modify-write checks write permission on its operand load and reports W/R = 1 on #PF | A missing-page ADD produced error 6 in user mode on AMD EPYC 9V74. Original Pentium Pro unverified |
| P21 | Delivery, IRET and the system instructions are sequenced by `p6_sys` and not by microcode | A design choice; only the clock counts differ |
| P22 | One handshake models the external acknowledge transaction | Delayed vectors tested for INTR and ExtINT. Electrical bus phases remain outside the model |
| P27 | The second-level cache replaces by a tree of three bits per set | Not published for the second level |
| P26 | A fault in the middle of FRSTOR leaves the registers already read; the environment is taken over at the end | V2 does not describe the partial state |
| P25 | FCMOVcc is one micro-op with two registers and the flags | The P6 takes two. Only the count differs |
| P24 | x87 destination updates depend on exception class | Register wrapping, memory suppression and precision completion checked against host x87. Verify on original P6 hardware |
| P23 | A register that is already null gets selector 0 at an outward RET or IRET | V2 does not say. QEMU does so for DS and ES but keeps the RPL bits in FS and GS. Not checked against a processor |
| P16 | F6 /1 and F7 /1 are TEST like /0, and shift /6 is SHL | Undocumented |

## Micro-ops of an instruction

`src/p6_urom.sv` holds the micro-ops in lines of up to four. D1 and D2 know only its 64 single lines; D0 also reads the further lines of a sequence. `tb/test_front.py` compares it with OPT
appendix C. It differs from Intel's counts here:

| Instruction | Intel | Here | Reason |
|---|---|---|---|
| SBB, SHLD, SHRD, RCL and RCR by 1 on memory | 4 | 5 | Load, store address, merge, operation, store data. They go through the sequencer |
| JCXZ, LOOP, LOOPE and LOOPNE | 2, 4, 4 | 1, 2, 3 | The jump unit tests a register for zero |
| RET, CLD and STD, BSWAP, POP ESP, DIV r8 | 4, 4, 2, 3, 3 | 3, 1, 1, 2, 2 | No need for more was found. The decoders track the direction flag |
| XCHG with memory, PUSHF | complex | 4 | Will change when bus locking and the system state are added |

## Limits

- No equivalence with Intel silicon is claimed.
- GTL+ levels, PLL, power, thermal and AC timing are outside the RTL.
- Errata and microcode update contents are not modelled.

### Selector queries and cache maintenance

VERR, VERW, LAR and LSL check descriptor visibility and type without
setting the accessed bit. ARPL raises the destination RPL when required.
These instructions report their results through ZF.

INVD and WBINVD require CPL 0. Both drain pending fills and invalidate the
instruction cache, data cache and L2. WBINVD sends modified data through
the eviction buffers in order from L1 to L2 to the package bus. Completion
waits for the last accepted writeback beat. INVD drops resident dirty lines.
The two-clock scan per clean L2 set is a model timing choice.

### Machine checks

The package accepts one error record per clock on mc_valid. mc_bank selects
one of five consecutive MSR banks, mc_code carries the 16-bit error code
and mc_addr is the physical address. mc_uc denotes an uncorrected error,
mc_pcc a corrupt execution context. These inputs model reports from
hardware units. The caches and bus do not generate ECC or parity events yet.

The global and per-bank enables reset clear. The implementation accepts
all-zero or all-one MCi_CTL writes and treats other masks as #GP. MC0_CTL
aliases the implemented writable bits of EBL_CR_POWERON (MSR 2Ah, V3
16.3.2.1 and table C-1). The platform model resets these bits to DEh and
uses bit 4, active low, to enable initiator hard-error reporting. Other
fields include active-low BINIT driver enable in bit 7. The package exposes
active-high transaction signals for both drivers. The model omits their
electrical timing and external bus reinitialization. Legacy MSRs 0 and 1
read the bank-zero address and status (V3 16.3.3).

An enabled hard response pulses berr and sets bit 29. Logging of hard
responses is independent of the global exception enable.
Bus hard responses set status bit 42, code 0810h and the request type
in bits 24 through 19 (V3 table 16-7). The model treats these errors as
uncorrected with a corrupt context. A simultaneous report in a different
bank retains its own record. Two enabled uncorrected reports cause
shutdown. Corrected errors can be polled. Enabled uncorrected errors cause
#MC at an instruction boundary,
or shutdown when CR4.MCE is clear or a machine check is already active.
As events are asynchronous, EIPV is clear. RIPV is clear for a hard response or timeout and otherwise depends on mc_pcc.

With BINIT enabled, the ROB watchdog counts intervals without retirement
(V3 table 16-7). The 150 MHz model uses 320 core clocks per 128 bus clocks
at 60 MHz. A carry from the 15-bit counter pulses binit after 10,485,760
core clocks. A retirement or exception at expiry takes priority. The
model resets both prescaler and counter on progress, reset, INIT, HLT,
shutdown or disable. The watchdog report uses bank zero, code 0400h,
bits 30 and 38, and no valid address. Timeout and hard-error flags remain
set until software clears the record. The platform must still complete
outstanding transactions before a stalled core can enter the handler.

### Bounds, overflow and alignment

BOUND reads both signed limits through the system port. A value outside
the inclusive interval causes #BR with the original instruction address.
INTO delivers vector 4 with the successor address when OF is set.

For ordinary MOB loads and stores, CPL 3 with CR0.AM and EFLAGS.AC set
enables #AC(0). The linear address determines alignment. A segment or
page fault takes priority. System-port accesses and special alignment
rules for multi-part x87 operands need further coverage.

### Local APIC

The package exposes the local APIC's message interface. It uses the
repository Pentium controller as a starting point, with a fifth LVT
entry for performance-counter overflow. The sender and receiver exchange
decoded messages. The external agent handles arbitration and checksums.
The APIC ID comes from the package input. APICBASE defaults to FEE00900h
for the bootstrap processor and FEE00800h for application processors.
Clearing the global enable lasts until reset.

The package samples `elect` during reset. With it low the external agent
assigns roles using `application_processor` (low for the bootstrap processor).
Tie both inputs low on a single processor. With `elect` high, `p6_mp`
implements the V3 7.5.6 election. Each processor requests a fixed, edge,
deasserted broadcast to destination 0Fh with vector 40h plus its APIC ID.
The first sender wins. The winner requests the final broadcast with
vector 10h plus its ID. All processors wait for this FIPI.

The external agent holds off grants until all processors are ready,
then grants in round-robin order so that every BIPI precedes the FIPI.
On a grant, assert `tx_ready` on the sender and `rx_valid` with the same
message on the other processors. The grant counts as local delivery.
Use distinct IDs 0 through 14. During election, keep normal interrupts
disabled and broadcast any bus or acceptance error on `mp_error` to all
participants in the transaction clock. An error latches `mp_shutdown`
and holds the execution core in reset until hardware reset.

After election an application processor keeps its execution core in reset
while the local APIC receives INIT and startup IPIs. The first accepted
edge-triggered SIPI selects CS = vector << 8, hidden base = vector << 12
and EIP = 0. Execution waits for both the startup vector and the L2 tag
sweep. Later SIPIs have no effect on the running core.

APIC data reads wait for the ROB head and older stores. Writes come from
retired stores. Neither allocates cache lines. Program aligned dword
register accesses. The timer prescaler counts core clocks. Until software
enables the APIC through SVR, the external pins deliver INTR and NMI
directly. The APIC exposes INIT and SMI messages at the package.
System management mode remains open.

### INIT on a running processor

The package accepts an INIT IPI or a rising edge on the active-high
`init_pin` input. Tie the pin low if unused. The processor waits for a
system sequence or locked instruction to finish, then uses the interrupt
boundary logic to cancel younger work. Fetch and rename stop while older
stores, the write-combining buffer and instruction fill drain. A target
that indefinitely withholds a grant can also delay INIT.

The pipeline, BTB, TLBs, integer registers and segment state reset. CR0
retains CD and NW and sets ET. The MSRs, x87 state and cache arrays stay
live. This follows the INIT description in V3 8.1 for cache retention,
where table 8-1 instead lists invalid caches. The BSP restarts at the
reset vector after the pin is released. An AP waits for a fresh SIPI.
Neither repeats the boot election.

### Memory types and physical access

The MTRR registers cover 88 fixed subranges below 1 MiB and eight variable
ranges with 36-bit physical addresses (V3 11.11). The TLBs retain leaf
PCD/PWT bits. Walks use the attributes of the referencing entry or CR3.
The core combines these bits with the physical memory type (V3 Table 11-4).
The package starts with MTRRs disabled. The program bench starts after
firmware setup with WB as the default. Software has to flush cached data
and translations when changing active mappings.

WB requests use the cache hierarchy. Other requests use a separate
32-byte port with a byte mask. The agent supplies the addressed data
and accepts masked writes on a clock with both nc_v and nc_grant.
Priority runs from retired stores through walker/system accesses, data
loads at the ROB head and finally instruction reads. Page marking reads
the original word before updating it on that grant. CR0.CD conservatively
bypasses the caches. The port models transactions and omits pin timing.

A single 32-byte write-combining buffer merges bytes from retired WC
stores. A later write wins for overlapping bytes. The buffer drains on
a full line, a conflicting store, a cache-side page walk or four idle
clocks. The idle interval is a modeling choice. Serializing operations
wait for the buffer to empty. A same-line instruction fetch also waits.

WT and WP data reads can allocate a clean L1 way. A masked direct write
invalidates the matching copy on grant. If both ways are modified, a
direct read returns its data without allocating. Instruction fetches,
page walks and system accesses outside WB bypass both caches. The design
does not allocate WT or WP lines in L2. A snoop of a clean L1-only
line reports HIT even on an L2 tag miss. Only dirty data causes HITM.

For an ordinary unaligned load subject to #AC, the MOB checks the page
translations and suppresses the data access. This preserves #PF priority.
For a load crossing a page boundary with a non-WB or APIC first page,
the MOB checks the second translation before issuing either device read.
A snoop invalidating the first cached line restarts the split load before
the second read can reach a device. A translation probe holds no data.
After an accepted UC, WC or APIC read, the MOB retains the returned
bytes through invalidations while waiting for the second half.
A head load denied a direct grant stays in M2 while eligible. A younger
load arriving in M1 saves its address in the load buffer for redispatch.
Higher priority stores and walks retain their arbitration priority.

### Self-modifying code

The MOB records fetched physical lines in two 256-bit bitmaps indexed by
bits 12 through 5 and 19 through 12. A store matching both requests replay
at the next instruction boundary. Both lines of a split store count.
A matching fetch in the same clock also counts, and a fetch racing a
retired store waits for the store to drain. Collisions can still cause
extra replays when a store matches the page of one fetch and the line
index of another. Different linear mappings of the same physical line
always set the same pair of bits.

### Resume flag at string boundaries

An interrupt between iterations of a repeated string instruction saves
RF in the return frame (V3 5.5.3). The microcode's internal count and
condition exits complete the instruction without reporting a taken
architectural branch. IRET restores RF for the resumed instruction.

### Exclusive memory access

V3 7.1.2 permits LOCK on memory destinations of ADD, ADC, AND, OR, XOR,
SUB, SBB, INC, DEC, NEG, NOT, BTS, BTR, BTC, XADD, CMPXCHG, CMPXCHG8B
and XCHG. A memory XCHG is implicitly locked. An invalid combination
raises #UD without requesting ownership.

The core drains older work before raising `lock_req`. The package agent
must complete conflicting operations before asserting `lock_grant`, then
exclude competing accesses and snoops until the request falls. It must
continue serving this core's transfers throughout ownership. The core
holds the request through the last buffered write, including split and
write-combined stores. This transaction model uses global exclusion even
for a single WB line that hardware could lock in cache.

The system sequencer rereads descriptors that need accessed or busy
updates under the same grant. It keeps ownership across a task switch.
The walker compares and updates page table entries in a single cache
operation or a single non-allocating grant. The agent must supply the
prior word on that grant. Integer read-modify-write operands require
write access before the load, including on both pages of a split device
operand (P20).
