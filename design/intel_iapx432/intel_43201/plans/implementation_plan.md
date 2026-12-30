# Implementation Plan: iAPX 432 General Data Processor (43201 and 43202)

**Status: stages 0 (specification), 1 (decoder and fetch unit), 2 (processor bus), 3 (address unit), 4 (integer programs), 5 (floating point), 6 (context-level faults and tracing) and 7 (first object operators, CALL and RETURN) done. 8 (object creation, storage, locks, block move, interconnect moves) done. Stage 9 is started: SET PROCESS MODE and READ PROCESS CLOCK; the conditional and surrogate port operators on FIFO and priority ports; SEND, RECEIVE and SEND PROCESS with suspension, dispatching and idling.** Results are in the reports of the [43201](../report/final_report.md) and [43202](../../intel_43202/report/final_report.md). The two chips form one processor and cannot be tested usefully apart, so this is the plan for both. The target is the architecture of Release 3.2: results, memory contents, faults. Original microcode, cycle timing and electrical behaviour are out of scope.

A and B to D numbers refer to the ledgers of the [43201](../spec/spec.md) and [43202](../../intel_43202/spec/spec.md) specifications. A stage is done when its checks run in `scripts/run_all.sh`.

## How the work is split between the chips

The original split is kept where it is documented [171873-001 pp.19 to 22]:

| | 43201 | 43202 |
| --- | --- | --- |
| Does | Takes in the instruction stream, decodes it, runs the microprogram | Forms addresses, holds the caches and registers, computes, drives the processor bus |
| ACD bus | Listens only | Drives address and data |
| Between them | Sends microinstructions (uI15 to uI0) | Returns status (IS6 to IS0) |
| Other pins | FATAL/, ALARM/, INIT/, CLR/, RDROM/ | PRQ, BOUT, PCLK/, CLR/ |
| Both | ICS, MASTER, HERR/, CLKA, CLKB | the same |

**The code on the microinstruction bus is not documented,** so this project defines its own. The pins will match in name, width and direction, but one of these chips could not work with an original partner chip.

## Main decisions

1. **An own microprogram runs the object operators.** The 53 object operators, the faults, process switching and interprocessor messages are long lists of memory accesses and checks. As separate state machines they would be hard to test and to change. The microprogram is written from chapter 10 of the manual, kept as readable source, and turned into a ROM by a script in the repository. Data operators need only a few steps each and use the same mechanism.
2. **Faults are designed in from the first stage that executes instructions.** The instruction pointer and stack pointer before the instruction are kept until it completes, and nothing is stored before the checks have passed. The 43204 and 43205 showed that such state is the hardest thing to add later.
3. **The bus side is the processor bus of the 43204 from the start,** with stretching, cancelling and bus errors. The processor can then replace the processor models in the joint test without changes.
4. **Signals sampled at one clock edge never feed logic at another edge directly,** and pad tests drive noise outside the valid times. This rule comes from the 43204 arbiter bug.
5. **Cache sizes are parameters.** The manual gives no entry counts. The flush rules are visible to software and must be exact; the sizes are not (43202 ledger B29).
6. **Disputed encodings and rules stay in one place each,** so that a later finding changes one line: the five opcodes of A1, the pop order of A6, the fault of B10, the index bits of B12.
7. **Floating point gets its own sequential unit.** The 8087 ALU in this repository computes everything in one clock, with 131-bit division, and treats faults differently. It serves as a comparison model only.

## Stages

| Stage | Chip | Module | Content | Rests on |
| --- | --- | --- | --- | --- |
| 0 | Both | Specification | Done, see below. No RTL | - |
| 1 | 43201 | `intel_43201_decoder` | **Done.** Class, format, data references, branch reference and opcode from a bit stream; faults for undefined codes | A1 to A4, A8, A9 |
| 1 | 43201 | `intel_43201_fetch` | **Done.** Instruction buffer, start at any bit, refill in 32-bit units, restart after a branch | - |
| 2 | 43202 | `intel_43202_bus` | **Done.** Processor bus master: all lengths, read-modify-write, stretch, cancel, bus error, overlapped writes | 43204 section 11, B32 |
| 2 | 43201 | `intel_43201_monitor` | **Done.** Follows the bus: instruction data, message signal on ICS | 43204 section 11, B32 |
| 3 | 43202 | `intel_43202_address` | **Done.** Access selector to physical address, both object caches, refinements, type, rights and length checks, Accessed and Altered bits | B4, B5, B29 to B31, B33, B34 |
| 4 | 43201 | `intel_43201_sequencer` | **Done.** Microprogram ROM and control, script that builds the ROM | A8 |
| 4 | 43202 | `intel_43202_alu` | **Done.** Character, short ordinal, short integer, ordinal and integer operators | B10, B12 |
| 4 | 43202 | `intel_43202_context` | **Done.** Context registers, operand stack with its top register, IP and SP before the instruction | A6, B35, B36 |
| 4 | 43202 | `intel_43202_execute` | **Done.** Takes the microinstructions, forms operand addresses, starts the other units | A9 |
| 4 | Both | `intel_gdp_core` | **Done.** Finished blocks connected. **First milestone, reached: programs with loops, stack and all operand forms run in one context** | - |
| 5 | 43202 | `intel_43202_fpu` | **Done.** Short real, real and temporary real, rounding, precision, invalid operands, exceptional results | B14, B26 to B28, B37 to B39, C1 to C4 |
| 6 | Both | Microprogram, `intel_43202_execute` | **Done.** Context-level faults, fault data area, tracing, BREAKPOINT, branches between instruction objects | B1 to B3, B40 to B45 |
| 7 | 43201 | Microprogram | **Done.** Access descriptors, rights, inspection, environments, CALL and RETURN. **Second milestone, reached: programs of several contexts and domains** | B17, B46 to B54 |
| 8 | 43201 | Microprogram | Object and refinement creation, storage allocation and release, locks, indivisible operators, block move, interconnect moves. **Done** | B20, B21, B55 to B65 |
| 9 | 43201 | Microprogram | Ports, carriers, SEND and RECEIVE, dispatching, process switch, timeout, process-level faults | B6, B9, B18, B19, B22, D2 |
| 10 | Both | Microprogram, timers | **Started:** SEND TO PROCESSOR, READ PROCESSOR STATUS, system timer, deadline and delay ports, DELAY PROCESS, service periods, idling. Initialization, 15 interprocessor messages, dispatching modes, ALARM/, processor-level faults, FATAL/, CLR/. **Third milestone: the processor starts from INIT with memory contents alone** | B16, B23 to B25, D3 |
| 11 | Both | `intel_43201`, `intel_43202` | Two chips with their documented pads, microinstructions over 16 lines, master and checker | A5 |
| 12 | System | Joint test | Two or three processors with real 43204s and 43205s in place of the models; loss of a bus and of a module while programs run | All above |

Until stage 10 the processor cannot start itself. The test loads the context registers through a port of `intel_gdp_core`. The chips of stage 11 do not have this port.

## Stage 0: result

Done on 2026-12-24. No RTL.

| Topic | Result |
| --- | --- |
| Data sheet against Release 3.2 (A5) | No contradiction found. Pins without a later source are kept as printed ([pins](../spec/chip_interface.md#1-pins-and-what-of-the-data-sheet-still-holds-a5)). Open: A7 |
| Memory accesses of an operator | [Rules, and what another processor can see](../../intel_43202/spec/memory_accesses.md) (B29) |
| Interface between the chips | [Microinstructions, status lines, ROM source format](../spec/chip_interface.md). Nine operators run as a trial and agree with AdaPX |
| Caches | [Keys, sizes and drop rules](../../intel_43202/spec/processor_behaviour.md#31-rules-of-this-project-ledger-b29-b30-b33) (B29, B30) |
| Queue entry to access descriptor (B9) | Entries have 8 bytes, not 6. AD index = displacement / 8 |
| Test images | `gdp_image.py` builds an image with a domain, communication object, carriers and port. AdaPX starts from it with a START message |

## What can be checked against an outside source

The repository's rules ask for a reference model that does not come from the same reading of the manual, and for real software. This is what exists:

| Area | Outside evidence | Strength |
| --- | --- | --- |
| Instruction encoding | Two transcriptions by others, already compared: same, apart from the five opcodes of A1 | Rules out copying errors, not errors in the manual |
| Integer operators | Ordinary arithmetic | Strong for results, none for fault rules |
| Floating point | The x87 unit of the host computer. A trial of 1/3 gave correct results in all three precisions and four rounding directions | Strong for normal numbers. Newer x87 units reject unnormal operands, so the model normalizes them first (43202 ledger B26) |
| Processor bus | The 43204 of this project | Consistency only |
| Object operators, faults, scheduling | AdaPX, an emulator of Release 3.2 by another author, from the same manual | Would find our own mistakes, not the manual's |
| Real programs | **None found for Release 3.2** | - |

**AdaPX is the only outside check for stages 6 to 10.** The user approved building and running it. It is built outside the repository from its own sources, and none of its code is copied here. `intel_43201/scripts/check_adapx.py` already compares decoding, operand formats and data operators ([results](../spec/spec.md#62-comparison-with-the-running-emulator)). Each later stage extends the comparison to its own operators before its RTL counts as checked: reference addresses in stage 3, branches in stage 4, object operators and faults from stage 6 on.

Agreement with AdaPX is not enough for sign-off, because it comes from the same manual. The chips cannot be signed off under the repository's rules until real Release 3.2 code or hardware results turn up.

## Risks

| Risk | Handling |
| --- | --- |
| Model and RTL share a misreading | The table above. Model and RTL take encodings and layouts from the checked tables in `spec/`, and every rule not in a table cites its page |
| Very long instructions. By the tables an instruction can reach 272 bits, if every combination is legal | The buffer holds a part and refills during decoding. The decoder keeps the decoded parts of three data references, so the longest instruction fits |
| An access or a fault in the middle of a long operator | Each operator gets a list of its steps, with the point after which it can no longer be undone. The test injects a fault at every step |
| The size of the microprogram | Shared routines (Store AD, Level Check, Object Locking, allocation, Send Common) are written and tested first |
| Several processors change the same object | The stage 9 and 10 tests run two processors on one memory; the visible order is listed in [memory_accesses.md](../../intel_43202/spec/memory_accesses.md) |
| Long simulation times | Blocks are tested alone first. Program tests run in parallel, each in about a minute |
