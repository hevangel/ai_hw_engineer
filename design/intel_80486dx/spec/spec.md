# Intel i486DX pipeline

This implementation targets Intel's original, single-clock write-through
i486DX. Intel describes overlapping instruction fetch, first decode, second
decode with effective-address generation, execution, and register write-back.
Its documented front end has 32 bytes of instruction prefetch storage.
[Intel hardware manual §2 and Figure 2-2](https://www.ardent-tool.com/CPU/docs/Intel/486/manuals/240552-001.pdf#page=49)
 · [Intel i486 microarchitecture paper](https://doi.org/10.1109/ICCD.1989.63352)

The first milestone implements those stages for a real-address-mode subset.
RESET starts at EIP FFF0h with CS F000h and hidden CS base FFFF0000h.
A far jump loads a real-mode CS base. The pipeline admits register moves,
ADD and XOR, aligned or unaligned word/dword MOV memory operands, short
jumps, immediate far jumps, NOP and HLT. The package exposes an unsupported
instruction stop so the incomplete instruction set is visible to tests and
integrators. Tests use the 1989 reset convention and the documented
address-generation interlock when a preceding instruction supplies a base
register. [Intel 240440-002 §§6.5 and 10.1](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)

The fetch interface requests aligned little-endian words from a modeled
instruction-cache port. A request holds its address until acknowledged and
a taken branch discards a pending response from the old path. The data port
accepts byte addresses with returned data in the low bits and holds stalled
requests. The cached CPU top translates and arbitrates instruction and data
requests before the shared L1. A separate port handles byte, word and dword
I/O after older stores drain.

Four posted writes can leave EX before the data port acknowledges them.
When the buffer is empty, a ready port accepts a write directly. Queued
writes drain in order. A full buffer interlocks EX, and a concurrent
dequeue frees the head slot for the next write. Loads and HLT currently
drain the queue. Intel's conditional one-miss read bypass needs the
write-buffer entries to track cache hits, which remains open.
[Intel 240440-002 §6.3](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)

## Unified cache integration

The cached top arbitrates the instruction queue and the posted data
port against one physically indexed and tagged L1. There are 128 sets,
four ways, 16-byte lines, and tree pseudo-LRU replacement. A warm hit
completes in one lookup. Data requests have priority when selecting
among new requests. A selected miss or write holds ownership to
completion. Data operands crossing an aligned word use two transactions.

MOV CR0 serializes the pipeline and discards stale prefetch. ET is fixed
high for the integrated numeric unit. CD and NW reset to one. CD suppresses
new fills. In the CD=1, NW=1 mode a store hit updates the resident word
and suppresses its external write. Write misses never allocate. The cache
requests fills in critical-word-first XOR order and uses the bus's
cacheability indication at the first and last beats. Matching snoops
and flushes prevent a pending line from being installed. A snoop
invalidates resident lines when NW allows it.

The current arbiter holds a fill until all beats complete and drains
posted writes before loads. Cache-hit stores update the shared array
when selected by the arbiter. Page-derived PCD/PWT, early restart,
reordered read misses, and native pin timing remain open.
[Intel 240440-002 §§5.1–5.6, 6.3 and 7.2.3](https://bitsavers.trailing-edge.com/components/intel/80486/240440-002_i486_Microprocessor_Nov89.pdf)

## Protected-mode boot subset

LGDT and LIDT read the operand image through the memory port. SGDT and
SIDT store the full 16-bit limit and 32-bit base. Real-mode
segment loads form a base by shifting the selector. Protected-mode
segment loads consult the GDT or LDT and validate the selector privilege,
descriptor type and presence. Readable code descriptors can load into
data registers. The cached base and size select instruction, stack and
data addresses. LAR, LSL, VERR and VERW report descriptor visibility
and type through ZF. A failed LAR or LSL leaves its destination intact.
Setting CR0.PE preserves the cached code privilege even if
the real-mode CS value has nonzero low bits.
The core acknowledges maskable external interrupts between instructions,
honors the inhibition after STI and stack-segment loads, and wakes HLT
when an interrupt is accepted. Real-mode INT and IRET use the interrupt
vector table. Protected 16-bit and 32-bit interrupt and trap gates can
transfer to another code segment through the GDT or LDT.
Software INT checks the gate DPL. A transfer to a more privileged ring
reads the destination stack from the current TSS and saves the old SS
and stack pointer before the flags, CS and instruction pointer. IRET
restores the outer stack and loads the code and stack caches. LTR accepts
available 16-bit and 32-bit TSS descriptors and marks them busy.
Protected indirect far jumps with a 16-bit offset resolve code targets
through the GDT or LDT and leave the stack pointer intact.
Protected far calls support direct same-ring code targets and 16-bit or
32-bit call gates. On a privilege change, a call gate copies its declared
parameters onto the destination stack. Far returns can discard the
parameters from both stacks and restore the caller's outer stack. Transfers to conforming code validate DPL without lowering the
current privilege on same-ring transfers. A far return that attempts to
enter a more privileged ring raises #GP with the selector error code.
Far calls, far returns and indirect far jumps raise #NP when
their target descriptor is valid and nonpresent. The error code gives
the selector so an operating system can load the target and retry.
Loads of valid nonpresent data and stack segments raise #NP and #SS,
respectively, with the selector error code.
Virtual-8086 tasks use paragraph segment bases with 16-bit default code
and stack sizes. A 32-bit interrupt gate to ring 0 saves the task's
data selectors in the extended frame. Ring-0 IRETD restores those selectors
and the virtual stack from the frame. Virtual-8086 I/O always checks the
32-bit TSS bitmap. Protected-mode I/O checks it when CPL exceeds IOPL.
Denied port operations and IOPL-sensitive virtual-8086 operations raise
#GP before touching the port or stack.
The later virtual-mode extensions of the Pentium do not exist here.
Real-mode startup also supports ENTER with nesting level zero.
PUSHA and POPA use the same stack sequence with paging enabled or
disabled. Operand size selects the register width and stack size
selects the width of the stack pointer arithmetic. POPA skips the
saved stack-pointer slot and commits registers after the final read.
A fault resets the sequence so a retry starts at the first slot.

The page walker uses CR3 to read a 4 KiB page directory and table. It
checks presence, user/supervisor access and write permissions at both
levels, and updates accessed and dirty bits. A data or instruction-fetch
translation fault writes CR2 and enters the page-fault gate with the
faulting instruction pointer and the P/W/U error bits. Fetch faults enter
the pipeline only when decoding needs the unavailable bytes. Paged INS
checks write permission on the destination before
consuming a port value. The prevalidation updates accessed bits without
writing the destination or setting its dirty bit. The walker caches the
most recent usable translation and clears it on
MOV CR3 or a paging transition. A paged store waits for the memory
response. A split-page store checks write permission on both pages
before issuing either write. A failed check reports the faulting linear
address without writing either half. A page fault in an x87 memory operand restarts the
instruction.
The current path omits page-level cache attributes.

The numeric unit receives escape instructions directly from EX and reads
or writes operands through the data port. The Linux probe exercises
FNINIT, FNSTSW and the legacy FNSETPM instruction. EM and TS cause
a device-not-available fault on x87 opcodes, and MP with TS does so
for WAIT.

An unmasked numeric error is reported at the next WAIT or waiting ESC
instruction. FNINIT, FNCLEX, FNSTSW, FNSTCW, FNSTENV, FNSAVE and the
FNENI, FNDISI and FNSETPM no-ops run without waiting. With CR0.NE set, the
waiting instruction takes vector 16 with its own address on the stack. With
NE clear, `ferr_n` is low while the error is pending, and the waiting
instruction is held until an interrupt arrives. The interrupt frame names the
held instruction, which runs again after IRET. A low `ignne_n` lets it run
despite the error. Device-not-available takes precedence over vector 16.
ASSUMPTION: a held instruction ends the one-instruction interrupt shadow of
STI and MOV SS, because otherwise the error could never be serviced.

The x87 pointers hold the address of the instruction including its prefixes,
and that of its memory operand. Real and virtual-8086 mode record linear
addresses, from which the unit forms its images. Protected mode records the
offset and the selector of the segment that was used, overrides included.
[Intel i486 Programmer's Reference Manual, Chapters 4, 6 and 9](https://bitsavers.trailing-edge.com/components/intel/80486/)

### Protected far jumps

The immediate or memory operand supplies the offset and selector.
The selector's descriptor determines whether to jump to code or switch
to an available 32-bit TSS in the GDT. The task switch saves the outgoing return EIP,
EFLAGS, registers and selectors, updates both busy bits, sets CR0.TS,
and reloads CR3 before validating the incoming LDTR and segment caches.
The new TSS is read before the old state is saved, so a fault on it still
belongs to the old task. Faults in the incoming LDTR and segments belong to
the new task and name its first instruction.
The incoming CS selector supplies the privilege level for validating
the code, stack and data segments unless the incoming task sets VM.
Task and gate transitions transfer the sequencer's full flags value
independently of the operand width of the triggering instruction.
CALL, a task gate, an interrupt through a task gate, and IRET with NT set also
switch tasks. CALL and interrupts store the back link and set NT. IRET checks
that the task it returns to is busy, and frees the old one. An error code goes
to the stack of the new task. The T bit of a TSS raises vector 1 before the
first instruction of the task. A switch to an 80286 TSS stops the model.
[Intel i486 Programmer's Reference Manual §§7.1–7.6](https://bitsavers.trailing-edge.com/components/intel/80486/)

### Protection

All references are to the i486 Programmer's Reference Manual.

- **Segment state (6.2).** Every segment register keeps its base, limit and
  access rights. The limit, type and null checks come before the bus cycle, for
  each data access, stack access, instruction fetch and branch target. Real and
  virtual-8086 mode use a limit of FFFFh. A stack-segment fault raises #SS, any
  other #GP. An operand that crosses the limit has no effect.
- **Privilege (6.6.1, 8.3).** HLT, LGDT, LIDT, LLDT, LTR, LMSW, CLTS, INVD,
  WBINVD, INVLPG and moves to and from CR and DR need CPL 0. CLI, STI and port
  accesses need CPL <= IOPL or, for ports, two clear bits in the I/O map. The map
  read is always two bytes. POPF and IRET change IOPL only at CPL 0, and IF only
  if IOPL allows it.
- **Returns to an outer ring (6.5.2).** DS, ES, FS and GS become null if the new
  ring may not use them.
- **Virtual-8086 mode (chapter 23).** INT n with IOPL 3 goes through the
  protected-mode IDT. With a lower IOPL it raises #GP(0). ARPL, LAR, LSL, VERR,
  VERW, LLDT, LTR, SLDT and STR raise #UD. IRETD with an EIP above FFFFh raises
  #GP(0).
- **Paging.** Implicit accesses to descriptor tables and the TSS use supervisor
  rights. Accesses to the stack of a ring-3 program use user rights.

### Exceptions

Each fault leaves the registers as they were before the instruction, except for
completed iterations of a repeated string instruction. All of them use one
delivery path. An error code holds the selector, the IDT bit and the external
bit. A second contributory fault, or a fault after #PF, becomes #DF. A fault
while #DF is delivered shuts the processor down (9.9.8).

Debug support (chapter 11):

- single step, after each iteration of a repeated string instruction;
- four breakpoint registers, for instructions and for data;
- GD, RF, and the T bit of a TSS.

With CR0.AM and EFLAGS.AC set, a misaligned operand at CPL 3 raises #AC (table
9-6). An x87 operand of 8 or 10 bytes needs an 8-byte boundary.

LOCK is accepted only before the instructions that chapter 26 lists, with a
memory destination. Otherwise it raises #UD.

`mem_lock` is the LOCK# pin, active high (240440-002 sections 6.3.2 and 7.2.6). It
rises with the first locked read and falls after the last locked write, or when a
fault ends the instruction. The system must not give the bus to another master
while it is high. These operations are locked:

- `XCHG` with memory, and an instruction with a LOCK prefix;
- setting the Accessed or Dirty bit of a page-table entry;
- changes of the Busy bit by LTR and task switches, and of the Accessed bit by task
  switches.

Posted writes go out first. A locked read ignores a cache hit and does not fill a
line, a locked write is not posted, and no code fetch runs in between. An entry or
access byte is read again under the lock, and only the A, D or B bit changes. If the
frame or the P, R/W or U/S bits of a page-table entry changed, the walk starts again.

ASSUMPTION: an access byte that is no longer of the expected type is written back as
it was read. With CR0.NW set, a locked access that hits stays in the cache, because
memory can be older than the cache in that mode.

ASSUMPTION: a load of SS takes no single-step trap. The trap comes after the next
instruction.

### Limits

- Not decoded, so they stop the model: BOUND, the decimal adjust instructions,
  CMPXCHG, XADD, BSWAP, REP LODS, LLDT and LTR from memory, and 32-bit INT, IRET
  and far transfers in real and virtual-8086 mode.
- Loading a data segment does not set the accessed bit of its descriptor.
- Data breakpoints see operands and stack accesses, not descriptor or TSS reads.
- #AC does not treat a 32-bit far pointer as a special case.
- LAR accepts interrupt and trap gates, as the i486 manual says. The shared 386
  core and the Pentium reject them, as the Pentium manual says.
