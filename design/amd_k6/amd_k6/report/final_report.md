# Verification report: AMD-K6

Interim report of 27 December 2026, for steps 1 to 10 of the
[plan](../plans/implementation_plan.md): the instruction decoder; the integer core of
scheduler, units X and Y, branch unit and registers; the caches, TLBs, load and
store units, store queue and memory control; the bus unit with its pins; and the microcode
sequencer with its ROM, the special registers, segment limits, real mode, protected mode, tasks and V86 mode;
events, debugging, system management mode, CPUID and the model-specific registers; the floating-point unit; the multimedia unit; branch prediction; Model 7, the self-test, boundary scan and clock control; and the top module with its pads.
Command: `scripts/run_all.sh`.

## Decoder

| Check | Result |
| --- | --- |
| Decode type, operations and length of the data sheet's 802 opcode rows, 24,020 encodings | PASS, with the corrections C4, C5 and C7 to C10 of the specification |
| Length of all opcodes in 16- and 32-bit code with size prefixes, against Capstone | PASS, 31,162 instructions |
| Random programs: the decoded operations, run by an interpreter, against Unicorn (registers, flags, stores, branch target) | PASS, 3,000 programs, 53,397 instructions in 48,280 clocks with 5,117 pairs |
| Pairing, prefix, line-end, LOCK and exception cases | PASS, 75 cases |
| Values passed to the microcode | PASS, 16 cases |

## Integer core

| Check | Result |
| --- | --- |
| AMD's sample code (OPT tables 2 to 4): each of 28 operations in each clock | PASS. In table 4 two operations differ from the print, which contradicts itself there (C11). Table 5 is MMX |
| Random x86 programs through decoder and core against Unicorn: registers, flags, stores, addresses after every retired group; branches predicted at random; stalls of code and memory; faults, which must leave no trace | PASS, 3,000 programs, 50,419 instructions, 1,199 faults |
| Shifts, rotates, multiply, divide, decimal, conditional moves in the units, against Unicorn | PASS, 13,400 instructions, 223 divide errors |
| Random groups of operations with scratch registers, wrong branches and special registers, against the interpreter | PASS, 3,000 programs, 104,663 groups, 5,856 wrong branches |
| Proofs of operand delivery, issue, renaming and in-order retirement ([plan](../plans/formal_plan.md)) | PASS, by induction, covers reached |

## Caches, TLBs, load and store path

The whole core runs on a board that it sees only through its pins (next section), with pages of
all kinds. After each instruction the registers and flags are compared with Unicorn's, at the end
all of memory, including the A and D bits.

| Check | Result |
| --- | --- |
| Random programs with paging, faults, user mode, segment bases, uncached and write-through pages, snoops | PASS, 1,000 programs, 15,924 instructions, 267 page faults, 4 of them of fetches |
| Programs that write into the code that follows, also through a second mapping | PASS, 1,000 programs, 28,027 instructions |
| Programs that replace many cache lines | PASS, 333 programs, 41,657 instructions |
| Directed rules: bus requests, line states, TLB, faults, order, SMC, clocks of OPT table 13, and the bus | PASS, 341 rules |
| Proofs of the store queue, TLBs, cache tags and states, and order of stores in the scheduler ([plan](../plans/formal_plan.md)) | PASS, by induction, covers reached; caches and TLBs with fewer sets |

The numbers are of seed 1. All simulation parts, those of the decoder, the integer core and the bus unit
included, also pass with seed 2.

## Bus unit and pins

The board of `tb/board.h` answers with random wait states, NA#, KEN#, WB/WT#, EWBE# and parity errors, and other
masters take the bus by HOLD, AHOLD and BOFF# and send inquiries. `tb/monitor.h` checks the pins in each clock
against DS chapters 5 and 6. Both see pins only, and the core programs above run with them.

| Check | Result |
| --- | --- |
| Bus unit and pins alone, all kinds of cycles: data, order, answers, protocol, inquiries, all clock ratios, RESET at any time | PASS, 4 seeds of 600,000 clocks of CLK: 273,598 requests, 56,972 inquiries, 12,554 cycles stopped by BOFF#, 54,178 overlapped. Also 40 seeds of 200,000 |
| Each arrow of DS figure 44 | Taken in each run |
| Proof against figure 44, for any core, caches and board ([plan](../plans/formal_plan.md)) | PASS, by induction, cover reached |
| Core: inquiries in each phase of fills and write-backs, BOFF#, NA#, EWBE#, A20M#, PCD, PWT, byte enables | PASS, part of the 341 rules |

## Microcode, segments and real mode

The ROM has 2,592 groups of four operations. `ucode/k6.py` is their source; lint checks that the ROM is
made from it. The core starts from RESET by itself, with the first fetch from FFFFFFF0h.

| Check | Result |
| --- | --- |
| Random programs with microcoded instructions in flat 16- and 32-bit code, with paging, faults, other bus masters, and signals that end string instructions between two rounds, against Unicorn | PASS, 1,000 programs, 10,279 instructions, 356 faults |
| Random programs in real mode: far transfers, interrupts, IRET, ports, segment loads, faults through their handlers | PASS, 500 programs, 19,152 instructions, 155 exceptions and 3,065 times exception 7 for x87 opcodes; 187 left before their end |
| Rules from Intel's manuals and the data sheet: segment and IDT limits, frames, invalid opcodes, LOCK, transfers, system registers, bytes and order of I/O, special cycles, SCYC, shutdown, code that changes itself | PASS, 207 rules |

## Protected mode

Descriptor tables, segment loads, far transfers through code segments and call gates, interrupts and exceptions with
error codes, inner stacks, returns to outer levels, IOPL and the permission map, and the descriptor instructions.

| Check | Result |
| --- | --- |
| Random programs, each with its own GDT, LDT, IDT, task state segment, stacks and pages, partly wrong ones, from random levels: segment loads, far transfers, gates, interrupts, returns, ports, flags, descriptor instructions, pages with rights. All of memory at the end, against QEMU 8.2.2 | PASS, 1,000 programs, 117 of them end in shutdown on both; 33 left |
| Rules that QEMU does not check, from Intel's manuals: limits and types of segments, room on inner stacks, the task state segment's limit, pairs of exceptions, EXT, accessed bits, LAR and LSL of every type | PASS, 428 rules |
| Cases of `design/i486_reference` | PASS, 314 cases |

QEMU leaves things out, so the comparison allows some differences, each only in its place: accessed bits of code
and of stacks from the task state segment, RF and EXT, the RPL that a call gate to conforming code leaves in CS, the error code of a
far jump beyond a limit, and W/R of a read-modify-write that faults. Programs in which the K6 found something that QEMU never looks at,
such as a limit, are counted as left; so are those where exceptions repeat without end. At first the mask for RF was too wide and
hid one real error, the third in the list below; it now fits only where flags or an error code lie.

The two seeds of `run_sim.sh` agreed when 64 more seeds, most with 700 programs, were run. These gave 22 differences. Each was
traced: none is an error of the K6. In most, QEMU does not check a limit or stores before it checks; some
programs ran into the middle of an instruction and met x87, MMX or addresses without memory; five led to a task
switch, which came with step 5c. The comparison now tells these cases apart, and 12 new seeds (8,400 programs) agree. As that made it more
tolerant, the 30 planted faults that only this test had found were run again; it still finds all of them.

## Tasks, V86 mode, VME and PVI

| Check | Result |
| --- | --- |
| Random programs with up to 30 more tasks of 16 and 32 bits, good and bad, reached by JMP, CALL, INT and exceptions, left by IRET; V86 mode through IRETD and tasks, with far transfers, flags, ports and interrupts. All of memory at the end, against QEMU 8.2.2 | PASS, 1,000 programs, 97 of them end in shutdown on both; 42 left |
| Rules that QEMU does not check or does not have, from Intel's manuals: what a switch saves and loads, every fault in the old task (which must change nothing) and the new one, their order, exceptions through task gates, entry to and exit from V86 mode, the redirection map; CLI, STI, PUSHF, POPF, IRET and INT n with each combination of VME or PVI, IOPL, VIF, VIP and IF, against a model of the manual's tables | PASS, 2,384 rules |

QEMU has neither VME nor PVI, so these are only compared with the model, which I wrote from the same manual as the
microcode, and with the cases of `design/i486_reference`, which other cores of this repository pass as well. In other places QEMU
does less than the manual asks; `tb/test_tasks.py` lists them, and its programs avoid them. The programs run JMP $+2 before a switch, because
QEMU otherwise saves arithmetic flags that are out of date. About 5% of the programs are left out of the comparison: the K6 found a limit
or a right that QEMU does not look at, or the program ended up somewhere without a defined result.

Beyond the two seeds of `run_sim.sh`, 16 more with 700 programs each agree here, and five of the protected mode test. The first seeds gave differences;
each was traced, and one was an error of the K6 (RF, below). The others were places where QEMU does less, or programs that ran into the middle of an instruction.
At one point my exemption for IRETD left out 15% of the programs; it is now asked only when a program's results differ.

The tests of earlier steps were also run with up to 20 new seeds. 14 programs differed, all because of the reference and not the K6: the model
of real mode took a stack access for one through DS when both segments overlap, the correction of Unicorn's ENTER wrapped each byte and not the address, and
Unicorn does not know F1h, reports a wrong address for a store to a page with code, accepts LOCK before LOOPE, and has no memory above 16 Mbytes. The tests know these cases now.

## Events, debugging, system management mode and the top

| Check | Result |
| --- | --- |
| SMI#, FLUSH# and STPCLK# at random times in a third of the random programs of the core, and in a fifth of those of protected mode; programs must not notice | PASS, part of the numbers above |
| Single step in random programs of real mode, against Unicorn and a model of the traps | PASS, 1,637 traps in 500 programs |
| Rules from the data sheet and AMD's developers guide, each without waits and with random ones: interrupts and their masks and shadows at each distance, order of events, Halt, stop grant, flush, INIT, shutdown; breakpoints of all kinds, sizes and distances, GD, DR4 to DR7, traps of tasks; the registers and state map of SMM, relocation, I/O traps and restarts of all sizes, failing RSM, NMI in SMM; external interrupts in V86 mode; CPUID and MSRs | PASS, 1,002 rules, those of the floating-point unit and MMX included |
| The top on a board: levels and floating pins in RESET, all clock ratios, drive strength, Tri-State Test mode, a program from FFFFFFF0h through an SMI# to Halt | PASS, 24 starts |

The expected results of the rules are my reading of the same documents as the design. No other model of the K6's SMM was available,
so an error that I made in both would stay hidden. The state map has fields whose format the data sheet leaves open (A72).

All random parts of the core, the protected mode and task tests were also run with 23 new seeds of 700 programs each: three while the tests of this step were
written, ten before and ten after the correction of SGDT. One difference of the last twenty was an error of the K6, SGDT and SIDT below. The other twelve were
gaps of the references: Unicorn runs some invalid opcodes, uses an empty DS and looks at the page behind the code first; and the test took a wrong size for BOUND.
The tests know these cases now, and the affected programs agree. One is a choice of my own: the D bit when the second half of a write faults (A86).
The planted faults below were not run again after these last corrections of the tests.

## Floating-point unit

| Check | Result |
| --- | --- |
| The unit alone against the processor of the test machine (Intel Xeon): random instructions and operands of all formats, all rounding and precision modes, a third with random exception masks, more than a quarter cancelled. Registers, tags, status and control word, pointers and store data | PASS, 4 seeds of 600,000 instructions in 299 forms, 667,000 cancelled, 267,000 with an unmasked exception |
| Whole programs on the core against the same processor, with page faults, INTR that switches the x87 context, CR0.TS, SMI#, unmasked exceptions and wrong branches | PASS, 300 programs with 33,009 stores, 5,276 reported exceptions, 9,918 changes to another program, 4,315 times exception 7 |
| Rules: FERR# and IGNNE# with 18 kinds of waiting instruction and 7 that do not wait, what ends the wait, exceptions 7 and 16, unlisted encodings, formats of the environment, x87 stores to code, breakpoints | PASS, part of the 858 rules above |
| Clocks | FADD, FMUL, FCOM, FLD, FXCH and FCHS: 2. FDIV and FSQRT: 16, 31 or 36, by precision. The data sheet gives only the first; the others are my own design (A89) |

All results but the transcendental ones have to be equal. For FSIN, FCOS, FPTAN, FSINCOS, F2XM1, FPATAN, FYL2X and FYL2XP1 the
comparison allows one unit in the last place, which a few percent of them need, and does not look at C1. The host is an Intel processor. A real K6 will differ from it
in these places, and its documents do not say how.

Lint passes. Yosys synthesizes all units, and the chip without its pads, without latches. On the two cache
arrays, and on the chip that contains them, its `check` pass does not finish; there `scc` looks
for combinational loops and finds none.

Beyond the seeds of `run_sim.sh`, 16 more of the x87 programs (12 with 700 programs each, 4 with 150) and 10 of the unit alone with 2 million instructions each, 8 more with 700,000,
agree. So do all but five programs of about 74,000 in new seeds of the older tests (real mode, levels, tasks, streams). In none of the five was the K6 wrong; they showed limits of the tests:
Unicorn takes the count of RET as signed, where the host processor and the manual do not (rules `ret.count` check this now); Unicorn reported the page fault of a page that it only
looked ahead to; INS of self-modified code was taken for a read; two programs ran through empty memory for longer than the test allowed. After the tests were changed,
the seeds of these five programs agree, and so do 24 further ones. The rest was not run again.

## MMX

| Check | Result |
| --- | --- |
| The multimedia unit alone against the MMX instructions of the processor of the test machine: all operations, with register, immediate and 32-bit operands, many at the edges of the elements | PASS, 3,000,000 operations |
| Programs on the whole core against the same processor, MMX mixed with x87, with everything that happens to the x87 programs: page faults, INTR that switches the context by FNSAVE and FRSTOR, CR0.TS, SMI#, unmasked x87 exceptions, wrong branches. 12 new seeds of 700 programs beyond those of `run_sim.sh` | PASS, 8,400 programs |
| Rules: exceptions 6, 7, 16 and 17 and their order, LOCK, encodings without an instruction, RESET and INIT, tags and TOS, x87 instructions on a wrong way, faults at the end of an operand, breakpoints, stores to code, FERR# and IGNNE# with eight kinds of MMX instruction | PASS, part of 1,002 rules |
| Clocks: latency and throughput of multiplications and of the other operations | As OPT table 1 (A99) |

The decoder's tests of DS table 12 and the proofs of the scheduler cover MMX too; the latter needed one more invariant, that a
multiplication is never bound to unit Y. All 15 proofs and covers, lint and the synthesis runs pass, `k6_mmx` among them.

## Branch prediction

| Check | Result |
| --- | --- |
| Random programs of loops, direct, indirect and recursive calls, deeper than the return stack, returns to other places, branches on data and stores into the code, in 16- and 32-bit code, with and without paging, against Unicorn after every instruction. A third of the runs turn some predictions around | PASS, the programs of `run_sim.sh` and four new seeds of 500: 2,000 programs, about 8 million instructions |
| Directed programs: a store to the target of a branch that follows at once, a translation that changes, a fetch that goes on into another page behind the bytes of the target cache, a 16-bit RET in 32-bit code, split and faulting stores on a wrong way | PASS |
| What empties the target cache: inquiry, WBINVD, replacement of the line, INVLPG, CR3, paging, user level, A20M# | PASS |
| Proofs: a hit of the target cache gives what was filled last for that branch and none that a store has written since; a drop of the store queue takes exactly the stores that it is asked for; the scheduler's properties with the new abort | PASS |

Clocks for a round of small loops, with memory that never waits:

| Loop | Clocks |
| --- | --- |
| DEC and JNZ | 1 |
| With one taken jump, with two | 2, 3 |
| Two jumps that share an entry of the target cache | 5 |
| A call and its return | 6 |
| Four calls deep | 22 |
| An indirect call and its return (the target is not predicted) | 16 |

A wrong prediction costs 3.9 clocks if the flag is set just before the branch, 2.9 with two instructions between, and 2.0 with four
(OPT table 12: 1 to 4). Built as SCH describes it, with resolution in row 4 and the abort at retirement, it cost about 6. The
scheduler now resolves a branch in any row and discards what is younger at once (C23). AMD's documents give no other clock counts
to compare with.

## What the tests found

Besides wrong operations in unit X (shift by 0, flags of DAA) these were
errors of design:

- **Three deadlocks.** An operation that needs bytes of two writers waits for the
  register file. Registers were first written only when a whole group retired;
  but the writer can be in the same group, or the reader can be what a branch in row 4
  waits for. AMD's scheduler patent, found while looking for the cause, writes
  each result by itself and also from row 4, and this is now built that way. The third
  came from a fault in front of such a branch (A8).
- **POP to memory** changed ESP before a store that can fault. The operations now have AMD's printed order.
- A **fault address** without the prefixes of the instruction before it.
- A load could miss the data of a queued store if a younger store had a fault.

In step 3:

- **Self-modifying code** stopped the core when the store shared a group with another
  store or a load: both were blocked as if they were behind it.
- The **first half of a split store** was not compared with younger code.
- A quadword that arrived in the clock in which a **store to its line** committed was decoded with the old bytes.
- Fetching **walked the page tables** with paging off, and twice for one miss.
- An instruction for the ROM **lost its prefixes** if it had to wait. Random programs found this only with
  a new seed; it has a directed rule now. The same error was in the test bench of step 2.
- A page table entry that another bus master takes away during the locked update left LOCK#
  without its write. Found by reading, while a planted fault was examined (A22).

In step 4:

- The **state Transition** went to Pipeline Address one clock too early if NA# came in it. Figure 44
  prints it so, but DS 5.34 forbids it (C21). Found by the monitor.
- **RESET** left HLDA, the sampled HOLD and the driver enables as they were. Found by the
  proof. The simulation now resets the unit at any time, but still would not notice HLDA (see below).

In step 5a:

- **LOOP** to an address behind the code limit faulted, but had already changed ECX: the scheduler held
  back registers for memory accesses that may fault, not for such jumps.
- **POPFD** could set RF.
- **Code that runs on behind offset FFFFh** went on at 0 instead of raising exception 13.
- An operand of 2 or 4 bytes that crosses 4 bytes within a quadword took **one bus cycle**; DS 5.41 asks for two.
- The second word of LES and similar operands **wrapped at 64 Kbytes** instead of raising exception 13.
- A fault in the ROM reported the **address of the next instruction**.
- The fetch unit read from an **old address after RESET**.

In step 5b:

- **A fault of an instruction from the short or long decoder** started its handler as if it still belonged to the decoders. A wrong branch in the handler then
  went on with x86 code at an address of the ROM. This was in step 5a already, whose tests did not find it.
- **The accessed bit of a new code segment** was written to the wrong address, because the check of the type
  overwrote the register with the descriptor's address.
- **LAR, LSL, VERR and VERW** with a selector beyond the table ran in a loop, and after the first correction left ZF as it was.
- The access byte with its new accessed or busy bit went to the **high byte of another register**: a byte operation
  on some temporaries means that. The assembler now rejects such operations.
- A task state segment that ends in the middle of SS and its reserved half was accepted (A45).

In step 5c:

- **RF** stayed set after IRETD or a task switch had loaded it, until the next exception. It has to end with the next instruction (PRM 17.3).
  Nothing could see this so far but the flags that a second switch or interrupt saves; the first random programs with RF in an image did.
- **POPF and IRET with VME** left TF as it was when the image had it clear.
- While it was written: the target of a direct JMP or CALL to a task lost the address of its descriptor on the way, so the
  busy bit went to the wrong place; and a register was overwritten before the new segment was loaded from it.

In step 5d:

- **POPF and IRET that clear TF** lost their single step trap: the next instruction could start before they were complete. The first random programs with single step found it.
- **SGDT and SIDT** wrote the limit before the base could fault, at the end of a segment or of a page. This was in step 5a already. The rule for this case
  existed, but looked at registers only; a random program with a new seed showed it. All fault rules of `tb/test_sys.py` now compare memory as well. A search
  of all paths through the ROM for a store in front of an access that can fault found no other one, except for frames below the stack pointer (A39),
  accessed bits, and strings, where each iteration stands for itself.
- **Programs of level 3 were not compared to the end** since step 5b. HLT became a privileged instruction there, and the test counted its exception as
  a reason to leave a program out, a fifth of all. Found because the number of programs left out looked too high. The registers after each instruction
  were still compared, but memory at the end was not. It is now, and no difference came up in the seeds below.

In step 6:

- **FSQRT with 24-bit precision** used 52 bits of its operand. If only the rest made the root inexact, PE and directed rounding were wrong. Millions of
  random instructions missed it; it showed when the operands were chosen near squares and near the largest BCD number.
- **UE and PE of transcendental functions** followed the computed value. They are set even if the result happens to be exact. The bench had
  not compared PE there.
- **Other cycles between the two interrupt acknowledge cycles**, such as a code fetch. This was in step 5d already. Its rules raise INTR when the bus is quiet;
  the x87 programs raise it at any time, and the bus monitor noticed.
- **The image of FNSAVE and FRSTOR in 16-bit code** wrapped at 64 Kbytes if a register began exactly there, instead of raising exception 13.
- While it was written: an x87 instruction without predecode bits raised exception 6; signals of the unit were used before their declaration, which only synthesis rejects.

In step 7, while it was written:

- **x87 operations on a wrong way** are taken back one per clock, and in the first of these clocks the unit did not yet say that it was busy. An MMX
  instruction that entered just then read a register with the value of the wrong way. Found by reading the code while a failing program was traced;
  the random programs did not hit it, and rules `mmx.kill.*` do.
- Two differences in the random programs were errors of the test: a program that stored into the data on which its own branches depend, and results of
  transcendental functions, which may be one unit off, left in registers that a later MMX instruction reads.

In step 8:

- A branch target cache entry that was **filled in the clock of a store** to its code became valid with the old bytes. Found by its proof.
- **A flag reader that a wrong branch discards** behind it in its own row left the scheduler holding row 3 for it for ever. The decoders and the
  microcode end a group at its branch, so the chip cannot reach this. Found while a proof of the new abort did not go through.
- New seeds of the older tests gave one difference, a limit of the test: Unicorn does not finish a store into its own instruction, and the test did
  not see that when the store crossed two pages. The version of step 7 fails on the same program.

## Model 7, self-test, boundary scan and clock control

| Check | Result |
| --- | --- |
| Self-test with stuck bits in each of its seven arrays | PASS, 141 runs |
| Top module as Model 6 and Model 7: the self-test takes 295,000 clocks, a stuck bit reaches EAX, INIT gives 0; the test port and all 281 bits of the boundary-scan register | PASS, 12 starts each |
| Rules for Model 7 and clock control, among them inquiries for a modified line while the clock stands | PASS, in `tb/test_pins.py` (1,046 rules in all) |

The self-test runs March C- with two backgrounds over the data and tag arrays of the caches and the TLBs. AMD describes neither its algorithm nor
the meaning of a result other than 0 (A111 to A113). The core is tested with the self-test switched off (`bist_off`). The clock of the core is gated
while its microcode only polls in Halt or stop grant; the time stamp counter and the bus unit keep their clock. Synthesis checks the gate, but no
timing analysis was run on it.

## New seeds after step 9

Ten new seeds (9101 to 9110) of 700 programs each of `real`, `levels`, `tasks`, `stream`, `vector`, `smc`, `x87` and `branch`. Eight programs differed, all
also with the RTL of step 8, and each was a limit of a test or of its reference:

| Difference | Cause | Now |
| --- | --- | --- |
| Real mode, ENTER, and a 32-bit RETF, with SP at the end of the segment | Unicorn wraps an access that crosses the limit | Modelled in `tb/test_real.py` |
| Real mode, an x87 instruction beyond the limit | Exception 7 comes first (CR0.EM); Unicorn has 13 | Modelled |
| Real mode, C7h with an undefined extension at the end of the segment | Either 6 or 13 | Assumption A119 |
| Real mode after step 8, seed 9007 | The same | A119 |
| Protected mode, flags after an IN | QEMU 8.2.2 reads 0 from a word port at an odd address; the board gives all ones | Left out if results differ |
| Protected mode, a jump to a task state segment with a limit of 2 GB or more (random bytes as a descriptor) | QEMU 8.2.2 holds the limit in a signed number and finds it too short: exception 10. With one page less than 2 GB both agree | Left out if results differ |
| Protected mode and tasks, random bytes: F6h or F7h with extension 1; LOCK where it is not allowed | QEMU 8.2.2 has exception 6 for the first (A120), and none for the second | Left out if results differ |
| Self-modifying code that becomes LOCK with an x87 store | Unicorn executes it, the K6 has exception 6 | Left out behind the exception |
| Tasks, CF after RCL with a page fault | QEMU 8.2.2 changes CF although the instruction faults | Left out if results differ |
| Self-modifying code, C6h/C7h behind a prefix | The test looked for the opcode before the prefix | Fixed |

The test of the tasks also stopped with an index error on an instruction of prefixes only; fixed.

## Doom and Quake

The RTL runs on a simulated PC (`tb/pc_board.cpp`) with the device models of the K5's board: 16 MB of memory, interrupt controllers, timer,
keyboard controller, VGA and an ATA disk. PC DOS 3.30 boots from the disk and runs the shareware game. Each frame that the chip draws is compared
with those that QEMU draws from the same disk. The bus protocol monitor checks the pins in every clock, and another master makes an inquiry every
1,024 clocks. Command: `scripts/run_games.sh doom|quake DIRECTORY`; the game files and ROMs are not in the repository.

| Run | Result |
| --- | --- |
| Doom 1.9 shareware `demo1` | PASS: 150 of 150 frames identical to QEMU, 207 million CLK, 246 million instructions |
| Quake 1.06 shareware `demo1` | PASS: 30 of 30 frames identical to QEMU, 219 million CLK, 189 million instructions |

![Doom drawn by the RTL](assets/doom.png)
![Quake drawn by the RTL](assets/quake.png)

*Frame 27 of the Doom run, during the screen melt, and frame 29 of the Quake run.*

The processor ran at twice the bus clock (BF = 110b) and the memory answered without wait states, so the instructions per clock of these runs
say little about a real K6.

Doom found the first fault that the design's own tests had missed: FSETPM raised exception 6, as assumption A93 then said
([post-mortem](../../../../failure_notes/2026-12-28-amd-k6-fsetpm.md)). `run_all.sh` does not run the games, because their files cannot be
in the repository.

## Planted faults

Decoder: 12, all found after tests were added for four. Integer core: 16. One
changed nothing that can be observed, and the redundant register that it affected was removed.
Of the other 15 simulation found 13; it finds all 15 since tight sequences of partial
writes, forwarding and faults were added. The proofs were run on the six faults in their scope and
found five; for the sixth, a lost result, a property was missing. With it they find all six.

Caches and memory path: 71. The first tests found 49. Two of the other 22 changed nothing that can be
observed: they showed conditions that were not needed, because the memory control takes stores first
anyway; these were removed. For the other 20 there were no tests. Most were rules that random programs
hit too rarely: INVLPG in the second way, a cache cleared by INVD, the unused half of a replaced sector,
a load of the second half of a split store. With the added rules all 69 are found.

The proofs were run on 22 of these faults and find 19, four of them only after properties were
added to the cache and queue proofs. The other three are in the scheduler: that it
notices each store to younger code, and keeps what follows from going on. Only simulation covers that.

Bus unit, pins and memory control: 73. Four changed nothing that can be observed: they were in conditions that
were not needed, which were removed. Of the other 69, simulation finds 66. The proof finds all 38 in its
scope, among them the three that simulation misses: BREQ while a cycle waits, and two registers without
reset. To get there, rules were added for five faults that the core tests missed at first (inquiries while code
is read, and for a line on its way to the bus), checks to the bus unit's bench for two, and properties to the
proof for three.

Microcode, sequencer, special registers and segment checks: 54. Two changed nothing that can be observed.
Four were in conditions that turned out not to be needed, which were removed. Of the other 48 the first
tests found 37; with rules added for the rest all are found. The first run of this check was void: the test of
real mode failed on the unchanged design as well, so each fault that got that far seemed to be found. The unchanged design
is now always among the candidates and has to pass.

Protected mode: 79, in the checks of descriptors and levels, the double fault rules, the flags, the permission map, and the start of
the fault handler. One changed nothing that can be observed: a restart after each load of SS, which was removed. The other
78 are found. Ten of them only after rules were added: pairs of instructions with a second fault while the first is delivered,
conforming code in a data segment register across a return, NT, TF and RF, SP = 0 on a 16-bit inner stack, LLDT of every type,
short task state segments, and LAR and its relatives beyond a table. The last one had looked like an endless loop that both processors
share, which the comparison left out; it now does so only if QEMU ends in shutdown. Nine faults were run twice, because a new
rule was wrong while they ran the first time.

Tasks, V86 mode, VME and PVI: 98. One changed nothing that can be observed, and the check that it removed is gone: the old LDT is already invalid when the
new selector is tested. One is the busy bit in the copy of the descriptor inside TR, which only the state map of SMM shows; since step 5d it is found too. The other
96 are found, 16 of them only after rules were added: RF, a task state segment inside the LDT, entry 0 of the GDT in use, the old LDT after a switch to a task without one, accessed bits,
the upper half of the saved EIP, a second fault while the first one of a new task is delivered, NT before a virtual POPF, RF and EIP of IRETD in V86 mode, and INT n with
a 16-bit task state segment. In the first run some faults counted as found because a test ran out of time on the busy machine; those were
repeated with more time.

Events, debugging and SMM: 86. Two changed nothing that can be observed: clearing the mark of an I/O instruction when SMM is entered, and a second mapping
of DR4 and DR5. Both are removed. The other 84 are found, 25 of them only after rules were added. Without these a processor with one of the following errors would have passed: SMI#
between STI and HLT, after which an interrupt could be lost for good; NMI blocked for ever after IRET of a task or INIT; a debug trap for an instruction that faulted; wrong
CR2, level or LDT after RSM; no exception for MOV DRn, HLT, RDMSR or RDTSC (with TSD) at level 3; one instruction between STI and CLI that is not enough for an interrupt.
Two faults, wrong memory at the change of SMIACT# and paging during the entry, are found by the random programs only.

Floating-point unit, its place in the scheduler, its microcode, FERR# and IGNNE#: 117. 17 changed nothing that can be observed. Two of these are equal
choices of a constant; the other 15 were in conditions that were not needed, and these were removed. One more was in a rule that was itself wrong, PE of exact logarithms
(above). The other 99 are found, 12 of them only after the tests were extended: operands near the smallest and largest numbers, a store unit that waits, zero
as BCD number, a load that ends while the unit is full, faults at the last byte of each x87 operand, real mode addresses above 1 Mbyte, and an error that FNCLEX has just
cleared. Four errors of the K6 came to light only through this work: FSQRT, PE and UE of transcendental functions, and the image of FNSAVE at 64 Kbytes.

MMX: 50 faults in the unit, the decoders, the scheduler, the registers and the core are all found, four of them only after rules or a clock test were
added: shifts by an immediate with a memory operand or the reg field of PSRAQ with CR0.TS set, a MOVQ that waits for the register that it overwrites, and
the clock in which a wrong x87 way is discarded. Two more changed nothing that can be observed, conditions that were not needed, and were removed.
The proofs were not run on these faults.

Branch prediction and the new abort: 64 faults. 58 are found, many only after tests were added: the first tests missed about half. Some are found by
clock counts only, and eight by proofs only, four of the store checks of the target cache among them. Of the other six, five are
equal checks, each covered by another one: the tag and the target of the target cache, and three events that empty it, which US 5,926,642 lists.
One is **not found**: the store queue keeping the first half of a discarded store that crosses 8 bytes. It takes a queue with one free entry at the
moment of the abort, which no test reached; the proof of the queue assumes the right request. Conditions that were not needed were removed. Faults
that were found early were not run again after the last changes.

Model 7, self-test, boundary scan and clock control: 34 faults. 33 are found, 8 of them only after tests were added: EAX after INIT when the self-test
failed; TRST# outside of RESET; when the pins and TDO change in the scan; SAMPLE/PRELOAD leaving the pins alone; SYSCALL from V86 mode; SYSRET with a
selector of level 0; and the line state after an inquiry into a stopped core. One is **not found**: stopping the clock although something is still under
way. In the clock rules the busy part was then mostly the bus unit, which is not gated, so the condition may be a safeguard only.

## Limits

- A branch with x87 operations on its wrong way waits for row 4 and for its group to retire, so a wrong prediction costs more there.
- The targets of indirect jumps and calls, far transfers and the branches of the microcode are not predicted beyond what the ROM holds (A108).
- The programs of `tb/test_branch.py` raise no exceptions; faults on wrong ways are in rules and in the tests of the integer core.
- NMI and INIT come in rules only, not in random programs, because their references cannot follow them; INTR also in the x87 programs.
- Self-test, boundary scan and clock control have no proofs. The analog parts that the data sheet lists for them, the PLL above all, are outside of the design.
- The proof does not cover parity. The monitor does not check BREQ while a cycle waits.
- In random programs other masters do not write to memory. Inquiries that take a line away, followed by a
  change of memory, are tested by rules only.
- The clock ratio is an input of the bench: the PLL is outside the design (A1).
- KEN# has to be the same when a cycle starts again after BOFF# (A32).
- Restrictions of the random programs of step 3: 16 Mbytes of memory; control registers
  do not change during a program; what assumption A18 allows is recognized and ends
  the comparison; an A bit is not compared for a page that was fetched, nor
  for one read by a read-modify-write that then faults, because Unicorn differs there.
- Never seen in random programs, only in rules: page tables that are in the data cache.
- QEMU does not check limits and types for data; these have rules only. No random program changes a table while it
  runs, or uses segments with a base, except in rules.
- The random programs of the integer core run with CR0.EM = 1, so that x87 opcodes in them raise exception 7. MMX is in the programs of `tb/test_x87.py` only, which run in 32-bit protected mode;
  in real mode MMX runs in rules only. The programs against QEMU contain no MMX.
- What F2XM1 and FYL2XP1 do outside of their ranges is not compared (A98), nor is C1 after transcendental functions.
- Reserved words of the environment, and x87 clocks other than those of the table, are not compared with anything.
- About a third of the random real mode programs, and a tenth of the others with microcode, end early: at an MMX
  opcode, a wild address, or a result that the manuals leave undefined. The references of those tests stop there.
- What ENTER, PUSHA and a far CALL that fault leave below the stack pointer is not compared (A39).
- Not proven: that the scheduler can never stop. The deadlocks above were found by simulation.
- Clocks are compared with AMD's three samples only. SCH describes the design
  before production; where it is silent the rule is marked as an assumption (A6 to A8).
- The host is an Intel processor. MMX results are fully defined by the manuals, so no difference to a K6 is expected.
