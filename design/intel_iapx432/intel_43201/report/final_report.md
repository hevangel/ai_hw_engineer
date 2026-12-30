# Report: intel_43201

**Programs of integer and floating-point operators and branches run on the RTL blocks of the 43201 and 43202 together (stage 8 of the [joint plan](../plans/implementation_plan.md), and part of stage 9). All 245 operators work (224 opcodes). Programs call through several contexts and domains, change environments, copy, restrict, amplify and inspect access descriptors, lock objects, move blocks, use the interconnect, and create objects and refinements. The test loads the first context, and the others exist before the program starts, as the architecture requires. Context-level faults enter their handler with the complete fault data area, and tracing works. Faults of the process and processor level still stop the processor. No real Release 3.2 code was available. The bus monitor is covered by the [43202 report](../../intel_43202/report/final_report.md).**

## Results

Command: `scripts/run_all.sh` (about three minutes on four CPUs). Tools: Verilator 5.020, Yosys 0.33, z3 4.8.12, not the project's Docker image.

| Check | Result |
| --- | --- |
| Tables, generated decoding tables, microprogram ROM | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbenches |
| Decoder, seeds 43201 to 43203 | About 157,000 instructions a seed, 0 failures |
| Programs, 8 object and 4 table cache entries, seeds 43201 to 43203 | 13,139 to 13,492 programs, 40,000 instructions, 1,558,000 to 1,597,000 accesses, 9.9 to 10.1 million checks a seed, 0 failures |
| Programs, 2 and 1 cache entries, seed 43201 | 13,634 programs, 40,000 instructions, 1,665,000 accesses, 10.6 million checks, 0 failures |
| Formal, prove and cover | Field parser, decoder, fetch unit and sequencer pass |
| Synthesis, Yosys generic | Fetch 1,267 cells, decoder 3,761 including the field parser (2,111) and tables (1,673), sequencer 8,706 including the ROM (6,972; 3,635 of 4,096 words are used). `intel_gdp_core` is checked as connections between finished blocks. No latches, no signal with two drivers |

## What the simulation covers

`gen_decoder_vectors.py` writes about 500 instruction objects a seed with all 245 operator rows in every format, 64 times each with random references. The test fails if one of these cases never occurs: each of the 224 distinct operators, each of the 32 bit positions, each reference and indirect form, the longest instruction (272 bits), an object that ends inside an instruction, an undefined opcode, a bus error, a jump while a read is under way, and an instruction that has to wait.

Compared for each instruction: first bit, length, operator, operand sizes and places, branch reference and every part of the data references.

**Programs.** `gen_program_vectors.py` writes random programs of 245 operators, in random rounding and precision modes, with every operand form, loops, forward and backward branches, and faults at every place where one can occur. After each instruction the test compares IP, SP, the top of the stack register, and every bus access in order with address, length, access code and data. The run fails if a listed case never occurs.

A program has up to four instruction objects: main, fault handler, trace routine and one more, reached by descriptors with and without the trace right. Trace mode, fault vector mode, rounding, precision and inexact control are random. Handlers and trace objects are sometimes missing, of the wrong type or beyond the end of the domain, and a bus error can hit any access, also those of the fault microprogram. A fault with a handler counts as one step: all its writes are compared, so every byte of the fault data area is. If the processor must stop, the test compares code, selector, displacement and exceptional result.

**Object operators.** The images have several contexts, domains, refinements of domains, type definition and type control objects, and a storage object. The random programs use them through CALL and RETURN. Then single instructions of the 45 object, process, port and processor operators are taken out of such programs and each is run again many times, with one thing changed: a bus error at each of its accesses in turn, each access descriptor, object descriptor and right that it reads changed, lengths of the next context on both sides of each limit, or a change by another processor in the middle of the operator. Every access is compared, so a stray write is found. The run fails if a fault that the manual lists for one of these operators never comes from it. Error 0207 has no step of its own in CALL (B54), and RETURN AND FAULT must show only 0004 itself, because it shares its other checks with RETURN. A lock that is taken must be tried again after 300 to 400 clocks.

Directed programs for the data operators: every operator has each fault that the table of data operator faults gives it (185 pairs), with a handler. A pair that is missing fails the run.

25 programs are written by hand and have answers known from elsewhere: a sum, a bubble sort, Fibonacci numbers up to the overflow, a greatest common divisor as a subroutine, an expression on the operand stack, a CRC-32 compared with zlib, the true remainder by the loop of [171860-004 p.8-18] compared with C's `fmod`, and a mean and standard deviation that must be the same as in C doubles, a sum whose fault handler replaces each overflow and returns, a full trace of a loop that must list every instruction in order, a subroutine in another instruction object with flow trace and breakpoints, a factorial by recursion with one context for each level, a type manager whose sealed counter only its own domain can open, a refined domain that hides an entry, a subroutine that raises a fault in its caller, a flow trace around CALL and RETURN with the codes of the manual, a context that gives its local objects back at RETURN, a subroutine that must not see the environments of its caller, and the locks, indivisible operators, block moves and interconnect moves with each of their own faults. The interconnect space holds a fixed pattern. A lock that is taken by another processor is tried 1, 2, 32 and 33 times. Of a long block move or creation, only some accesses get a bus error or a changed value. The creation operators have a program of their own, which uses each new object and refinement at once and shows their faults; limits of storage blocks, claims and object tables are changed on both sides. Four programs run a second time with a byte of code that cannot be read.

## What the proofs show

- **Division of the stream.** The meaning and length of a field never depend on bits behind it. Together with the rule that a field is taken only when all its bits are there, the result does not depend on how the stream arrives.
- **Fetch.** Any bit of the object appears at its place with its value, for every timing of memory and decoder, after a restart at any bit, and with an old answer still on its way. Reading never stops before the end of the object, and a bus error is reported only for the current stream.
- **Decoder.** The next instruction starts right behind the last one. A finished instruction is held until it is accepted.

- **Sequencer.** For any instruction and any answers: a microinstruction starts only when the 43202 is ready and has as many words as the table says; every wait ends when the 43202 becomes ready; after a fault the operator's ID is sent and the fault microprogram starts, from every state; after class 3 nothing is sent until there is a new instruction pointer; COND, and only COND, starts the trace microprogram of the operator in place of the next instruction. The proof takes from `gen_microcode.py` that the ROM holds only defined microinstructions.

The contents of the decoding tables are not proved. The simulation checks them.

## Planted faults

30 faults, one at a time. Simulation finds 26. The proofs of the fetch unit find the other four: an answer that arrives with a restart, bits after the end of the object, the limit of 65,536 bits, and a bus error from the old stream. The last two were missed at first; the proof was extended.

Stage 4: 30 faults in the sequencer, fetch unit, execution, context, address and arithmetic blocks, one at a time.

| Found by | Faults |
| --- | --- |
| Program test as first written | 19 |
| Program test in its final form. The first run was cut off before it reached them | 2 |
| Program test after it was extended with branches to the exact end of the code and a shorter time limit per instruction. Both were missed at first | 2 |
| Only the proofs: a byte pushed with an undefined upper half, and reading beyond the last address | 2 |
| Planted directly for the proofs (sequencer 2, context 1, arithmetic 2) | 5 |

One more change to the arithmetic unit turned out to be logically the same as the original and is not counted. The unmodified RTL passes the same runs.

Stage 5: the program test finds all 8 faults planted in the connection of the floating-point unit: type and width of the second operand, integers sent to the wrong unit, rounding, precision, inexact control, lost fault, wrong fault code. Faults inside the unit are in the [43202 report](../../intel_43202/report/final_report.md#planted-faults).

Stage 6: 58 faults in the sequencer, execution and context blocks and in the microprogram, one at a time. The unmodified RTL passes the same run.

| Result | Faults |
| --- | --- |
| Found by the program test | 53 |
| Found only by the proofs: call depth kept after a fault, a jump kept after a fault | 2 |
| Changes nothing: the decoder already gives operator 0 for what it cannot decode | 1 |
| Showed that a line of the RTL had no effect; the line was removed | 1 |
| Changes nothing, because no fault type above 7 exists. A stronger version was found by the program test | 1 |

Three more faults planted directly against the sequencer proof, in the operator ID, the trace entry and class 3, were found.

Stage 7: 66 faults in the microprograms of the object operators and in the sequencer, execution, context and address blocks, one at a time. Four of them did not pass the microprogram generator at first and were planted in another form. The unmodified RTL passes the same runs.

| Result | Faults |
| --- | --- |
| Found by the program test | 57 |
| Missed at first, found after the program test was extended: upper bits of a dynamic type, the last byte of INSPECT OBJECT's target, the two smallest lengths of a new context, the time between two tries of a lock | 5 |
| Found by the address unit test: an entry beyond the end of memory and, after an extension, the last byte of an entry | 2 |
| Found only by the sequencer proof: the operator of an undefined opcode | 1 |
| Showed that a microinstruction of the RTL was used by no routine; it was removed | 1 |

After a last change to the test, 2 of these faults were missed again: copying an AD to an object of the same level, and environment 2 left in place by CALL. Only luck had found them before. Both now have cases of their own, and so do the operator faults that did not come up with every seed. [`check_planted_faults.py`](../scripts/check_planted_faults.py) repeats 65 of the 66 faults; the last one concerned the line that was removed.

Four more were planted directly against the proofs of the context and address units. The proofs found two, and the address unit test the other two, which concern the loading of registers that the proofs take as given.

Stage 8, first part: 24 faults in the new microprogram and in the execution block, one at a time. [`check_planted_faults.py`](../scripts/check_planted_faults.py) now repeats 89 faults; all behave as listed there, and the address unit test or a proof finds the 2 that the program test does not.

| Result | Faults |
| --- | --- |
| Found by the program test | 23 |
| Missed at first: the selector of a memory fault kept after END. The program test now has a CALL that faults behind a lock | 1 |

In the same runs, a fault of stage 7 that was found only by the address unit test, an entry beyond the end of memory, is now found by the program test too.

Stage 8, second part: 36 faults in the creation microprogram and in the execution block. [`check_planted_faults.py`](../scripts/check_planted_faults.py) now repeats 125 faults; all behave as listed there, and the address unit test or a proof finds the 2 that the program test does not.

| Result | Faults |
| --- | --- |
| Found by the program test as first extended | 31 |
| Missed at first, found after values or programs were added: the end of a stack object table, a claim and a storage block of just the needed size, the clear limit, a storage block that ends beyond the address space | 5 |

The new mix of random programs also lost two older faults (restriction without Delete Rights, the unit count of a block move). Both now have hand-written cases.

Stage 9, first part: 6 faults in the microprogram of SET PROCESS MODE and READ PROCESS CLOCK, all found by the program test. [`check_planted_faults.py`](../scripts/check_planted_faults.py) now repeats 131 faults. The new mix of random programs had lost two older faults (the level of a refinement at ENTER ENVIRONMENT, the type test of RETRIEVE TYPE DEFINITION); both now have hand-written cases.

Stage 9, second part (CONDITIONAL SEND and CONDITIONAL RECEIVE): planted faults in the new microprogram and in the interconnect register of the address unit. Two were missed at first, the link from the tail of a carrier queue and the order of a priority queue; hand-written port states now find both.

One flaw of the test itself appeared with the new mix of programs: a single-instruction case could start from a program that had overwritten its own instructions, so the model and the RTL read different code. The committed RTL showed the same mismatch. Such cases are now left out.

Stage 9, third part (surrogate send and receive): 15 faults in their microprogram. [`check_planted_faults.py`](../scripts/check_planted_faults.py) now repeats 180 faults; all behave as listed there. The one missed at first (the message bits of a waiting surrogate) got a hand-written case, as did an older fault that the new mix of programs had lost (the top-of-stack register at ADJUST STACK POINTER). The fault and trace routines now stand at the start of the ROM, so that the sequencer covers no longer depend on the length of the other routines.

Stage 9, fourth part (SEND, RECEIVE, SEND PROCESS, suspension, selection and binding): 24 faults in their microprogram. [`check_planted_faults.py`](../scripts/check_planted_faults.py) now repeats 204 faults; all behave as listed there. The one missed at first, two environments swapped at binding, was found after the second process of a hand-written program got an environment.

Stage 10, first part (SEND TO PROCESSOR, READ PROCESSOR STATUS and the system timer): 11 faults in their microprogram and in the timer, all found by the program test. [`check_planted_faults.py`](../scripts/check_planted_faults.py) now repeats 215 faults.

Stage 10, second part (deadline and delay queues, DELAY PROCESS, service periods, idling): 26 faults in the microprogram and the timer. Two were missed at first and got directed cases: an insertion into a deadline queue in front of an entry, and, with a better planted fault, a delay that ends exactly now. The new mix of programs also lost three older faults (the status bits of SET PROCESS MODE, the dispatching mode at DELAY PROCESS and a timeout that is due with a trace event); each now has a directed case. [`check_planted_faults.py`](../scripts/check_planted_faults.py) now repeats 241 faults.

## Defects found in stage 8

One in the RTL, found by the program test before the commit: the new interconnect bit of the resolve operation was also read from a stale word while the test loaded registers, so the load failed.

In the creation operators the program test found two mistakes of the reference model before the commit (a bus error was taken to release the storage lock; PSO Lock Fault named no selector), and one of both model and microcode: a storage block that ends beyond the address space was used, and the addresses wrapped around in the RTL (B65).

Gaps in the comparison with AdaPX, shown by the new mix of random programs, each now handled and counted in the output: a CALL that pops below the first stack element was not recognised; selector and displacement after fault 0020 were compared although undefined; a program that changes its own allocation level (B48).

## Defects found in stage 7

None in the RTL by the outside comparison. One in the comparison itself: `check_programs.py` was meant to end a program when an environment's descriptor is overwritten (B50), but left out every operator whose name begins with RET, so also RETRIEVE TYPE DEFINITION. In the run of 200,000 instructions this gave one false difference in COPY PROCESS GLOBALS. The names are now written out.

## Outside evidence

**Decoder.** The expected values come from `gdp_encoder.py`, whose instructions the AdaPX emulator decodes to the same operators and lengths, with the same operand formats, except for the five opcodes of ledger A1. RTL and encoder both take the codes from the tables in `spec/`, so an error in a table would not be found here. The tables agree with two transcriptions by others (specification, section 6.1).

**Programs.** `python3 scripts/check_programs.py PATH/libadapx.so 50000` runs the same kind of random programs in AdaPX and in the reference model `gdp_core.py`, one step at a time. It compares both pointers, the stack, all memory with both status words, the fault code, the trace data, and after 7,433 faults the fault data area. Result for 200,061 steps: no unexplained difference. All 42 object operators ended normally in both, the rarest being RETURN AND FAULT (19), SURROGATE RECEIVE (48) and SURROGATE SEND (51). AdaPX cannot be given contents for its interconnect space, which therefore holds zeros in this comparison. Explained ones:

| Difference | Instructions |
| --- | --- |
| Pop below the first stack element: AdaPX faults, the model does not (B35) | 611 |
| Index shared by operands of different length: AdaPX scales it twice (A9) | 365 |
| 0020 together with a stack fault: AdaPX reports the stack fault (B35) | 12 |
| Stack overflow or 0020: AdaPX leaves the pops out of the SP it reports | 41 |
| Object operator, branch between instruction objects or BREAKPOINT that ends at the last address (B36) | 72 |
| Trace object not usable: AdaPX goes on without a trace (B43) | 187 |
| An environment's descriptor is overwritten: AdaPX uses the new one at once, the model only after an ENTER (B50) | 29 |
| ADJUST STACK POINTER to an odd place or below the first element (B52) | 19 |
| AMPLIFY RIGHTS with a type control object that is refined or has no access part (B49) | 34 |
| RETURN after a trace event of the same step (B51) | 11 |
| RETURN with local objects that were not allocated in order (B53) | 3 |
| A block move or lock in an object without a data part: AdaPX reports a segment overflow, the model an object descriptor type fault | 2 |
| The program writes the process object through a lock, block or indivisible operator: not defined while it runs | 215 |
| A fault of a creation operator that no resources repair: AdaPX also writes the Allocation Fault Area (B60) | 24 |
| A type control object with a reserved object type (B62) | 21 |
| An operand that is changed, without write rights and beyond the end: AdaPX reports the other fault | 2 |
| Fault 0020: AdaPX does not say that the result goes to memory | 1 |

Some faults have no code in AdaPX, and only the fault itself is compared. In 280 more cases an operand overlapped the running context, which the manual does not define, and 5 undefined opcodes have no rule. Two results of object operators are set equal before the comparison, because the manual does not define them: what ADJUST STACK POINTER uncovers, and the Accessed and Altered bits that INSPECT OBJECT shows, which AdaPX does not keep. Three things are left out of the comparison of the fault data area: fields that the manual leaves undefined (B42, B45), the Trace Enable bit in the saved process status, which AdaPX updates at other times, and the top-of-stack register, which AdaPX does not have (its Stack Full bits are always 0). AdaPX comes from the same manual, so this agreement does not show that the manual was understood correctly.

For stage 9, AdaPX gets the chapter 11 opcode of SET PROCESS MODE, SEND, RECEIVE and SEND PROCESS (A1). When a process is unbound, AdaPX binds the next one in a second step, and the comparison goes on in the new process. SEND, RECEIVE and SEND PROCESS are also compared alone on 40,000 random port states (`scripts/check_switch.py`). AdaPX keeps the carrier locked at SEND PROCESS (B76), and the manual is followed. The result of READ PROCESS CLOCK is not compared, because AdaPX counts the time used in the service period (B67). With a process object other than the current one AdaPX tests differently (28 cases), and an environment in the interconnect space has no rule (B68). The table above is from the run of stage 8.

The port operators are compared with a copy of AdaPX whose queue entries have 8 bytes (B9), both inside the random programs and alone on 40,000 random port states (`scripts/check_ports.py`). AdaPX checks the sizes of port objects first and stores nothing when an operator faults after its first change; such cases end the program and are counted. The other comparisons above also use this copy.

**Floating point.** `python3 scripts/check_float_adapx.py PATH/libadapx.so` runs single instructions of all 62 floating-point operators in AdaPX: 99,200 cases with the same results, fault codes, exceptional results and Inexact Result bit, apart from 131 large conversions (B42). AdaPX and the model share the readings B26, B27, B37 and B39 of the 43202, so these stay open.

## Open

- Real Release 3.2 code: none found.
- A1 (five opcodes), A8 (fault for an undefined opcode), A9 (one reference for two operands), and B35 and B36 of the 43202 (limits of the stack and the instruction pointer), B40 to B45 (faults inside fault handling, contents of undefined fields, faults of trace events), B46 to B54 (order of checks in CALL and RETURN, refined domains, environments after RETURN, storage given back, places of faults), B55 to B59 (locks, block move, indivisible and interconnect operators), B60 to B65 (object creation and storage), B66 to B68 (process mode and clock, environments), and B69 to B78 (ports, process switching and idling), B79 and B80 (SEND TO PROCESSOR and the system clock), B81 (the selector of a null access descriptor), and B82 to B85 (deadlines, DELAY PROCESS, service periods, waking).
- All object operators work. Receiving a message from another processor, a stopped processor, faults of the process and processor level and initialization are the rest of stage 10. The trace mode is still loaded by the tests; SET CONTEXT MODE sets rounding and precision.
- `run_coverage.sh` is still the template and does not work for this chip.
