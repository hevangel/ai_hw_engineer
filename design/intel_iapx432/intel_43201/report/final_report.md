# Report: intel_43201

**Programs of integer and floating-point operators and branches run on the RTL blocks of the 43201 and 43202 together (stage 6 of the [joint plan](../plans/implementation_plan.md)). 200 of 245 operators work (180 of 224 opcodes), in one context that the test loads. Context-level faults enter their handler with the complete fault data area, and tracing and branches between instruction objects work. Faults of the process and processor level still stop the processor. No real Release 3.2 code was available. The bus monitor is covered by the [43202 report](../../intel_43202/report/final_report.md).**

## Results

Command: `scripts/run_all.sh` (about two minutes on four CPUs). Tools: Verilator 5.020, Yosys 0.33, z3 4.8.12, not the project's Docker image.

| Check | Result |
| --- | --- |
| Tables, generated decoding tables, microprogram ROM | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbenches |
| Decoder, seeds 43201 to 43203 | About 157,000 instructions a seed, 0 failures |
| Programs, 8 object and 4 table cache entries, seeds 43201 to 43203 | 483 to 506 programs, 40,000 instructions, faults and trace events, 2.3 to 2.5 million checks a seed, 0 failures |
| Programs, 2 and 1 cache entries, seed 43201 | 499 programs, 40,000 instructions, faults and trace events, 2.3 million checks, 0 failures |
| Formal, prove and cover | Field parser, decoder, fetch unit and sequencer pass |
| Synthesis, Yosys generic | Fetch 1,267 cells, decoder 3,761 including the field parser (2,111) and tables (1,673), sequencer 2,980 including the ROM (1,242). `intel_gdp_core` is checked as connections between finished blocks. No latches, no signal with two drivers |

## What the simulation covers

`gen_decoder_vectors.py` writes about 500 instruction objects a seed with all 245 operator rows in every format, 64 times each with random references. The test fails if one of these cases never occurs: each of the 224 distinct operators, each of the 32 bit positions, each reference and indirect form, the longest instruction (272 bits), an object that ends inside an instruction, an undefined opcode, a bus error, a jump while a read is under way, and an instruction that has to wait.

Compared for each instruction: first bit, length, operator, operand sizes and places, branch reference and every part of the data references.

**Programs.** `gen_program_vectors.py` writes random programs of 200 operators, in random rounding and precision modes, with every operand form, loops, forward and backward branches, and faults at every place where one can occur. After each instruction the test compares IP, SP, the top of the stack register, and every bus access in order with address, length, access code and data. The run fails if a listed case never occurs.

A program has up to four instruction objects: main, fault handler, trace routine and one more, reached by descriptors with and without the trace right. Trace mode, fault vector mode, rounding, precision and inexact control are random. Handlers and trace objects are sometimes missing, of the wrong type or beyond the end of the domain, and a bus error can hit any access, also those of the fault microprogram. A fault with a handler counts as one step: all its writes are compared, so every byte of the fault data area is. If the processor must stop, the test compares code, selector, displacement and exceptional result.

Directed programs come first. In them every operator has each fault that the table of data operator faults gives it (185 pairs), with a handler. A pair that is missing fails the run.

Eleven programs are written by hand and have answers known from elsewhere: a sum, a bubble sort, Fibonacci numbers up to the overflow, a greatest common divisor as a subroutine, an expression on the operand stack, a CRC-32 compared with zlib, the true remainder by the loop of [171860-004 p.8-18] compared with C's `fmod`, and a mean and standard deviation that must be the same as in C doubles, a sum whose fault handler replaces each overflow and returns, a full trace of a loop that must list every instruction in order, and a subroutine in another instruction object with flow trace and breakpoints.

## What the proofs show

- **Division of the stream.** The meaning and length of a field never depend on bits behind it. Together with the rule that a field is taken only when all its bits are there, the result does not depend on how the stream arrives.
- **Fetch.** Any bit of the object appears at its place with its value, for every timing of memory and decoder, after a restart at any bit, and with an old answer still on its way. Reading never stops before the end of the object, and a bus error is reported only for the current stream.
- **Decoder.** The next instruction starts right behind the last one. A finished instruction is held until it is accepted.

- **Sequencer.** For any instruction and any answers: a microinstruction starts only when the 43202 is ready and has as many words as the table says; every wait ends when the 43202 becomes ready; after a fault the operator's ID is sent and the fault microprogram starts, from every state; after class 3 nothing is sent until there is a new instruction pointer; COND, and only COND, starts the trace microprogram in place of the next instruction. The proof takes from `gen_microcode.py` that the ROM holds only defined microinstructions.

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

## Outside evidence

**Decoder.** The expected values come from `gdp_encoder.py`, whose instructions the AdaPX emulator decodes to the same operators and lengths, with the same operand formats, except for the five opcodes of ledger A1. RTL and encoder both take the codes from the tables in `spec/`, so an error in a table would not be found here. The tables agree with two transcriptions by others (specification, section 6.1).

**Programs.** `python3 scripts/check_programs.py PATH/libadapx.so 50000` runs the same kind of random programs in AdaPX and in the reference model `gdp_core.py`, one step at a time. It compares both pointers, the stack, all memory with both status words, the fault code, the trace data, and after 7,506 faults the fault data area. Result on 2026-12-25 for 200,016 steps: no unexplained difference. Explained ones:

| Difference | Instructions |
| --- | --- |
| Pop below the first stack element: AdaPX faults, the model does not (B35) | 403 |
| Fault in both, but AdaPX gives no code | 1,883 |
| Index shared by operands of different length: AdaPX scales it twice (A9) | 380 |
| 0020 together with a stack fault: AdaPX reports the stack fault (B35) | 14 |
| Stack overflow or 0020: AdaPX leaves the pops out of the SP it reports | 44 |
| Branch between instruction objects or BREAKPOINT that ends at the last address (B36) | 113 |
| Trace object not usable: AdaPX goes on without a trace (B43) | 82 |
| Conversion of a number beyond 2**32: no Inexact Result in AdaPX (B42) | 1 |

In 180 more cases an operand overlapped the running context, which the manual does not define, and 7 undefined opcodes have no rule. Three things are left out of the comparison of the fault data area: fields that the manual leaves undefined (B42, B45), the Trace Enable bit in the saved process status, which AdaPX updates at other times, and the top-of-stack register, which AdaPX does not have (its Stack Full bits are always 0). AdaPX comes from the same manual, so this agreement does not show that the manual was understood correctly.

**Floating point.** `python3 scripts/check_float_adapx.py PATH/libadapx.so` runs single instructions of all 62 floating-point operators in AdaPX: 99,200 cases with the same results, fault codes, exceptional results and Inexact Result bit, apart from 131 large conversions (B42). AdaPX and the model share the readings B26, B27, B37 and B39 of the 43202, so these stay open.

## Open

- Real Release 3.2 code: none found.
- A1 (five opcodes), A8 (fault for an undefined opcode), A9 (one reference for two operands), and B35 and B36 of the 43202 (limits of the stack and the instruction pointer), B40 to B45 (faults inside fault handling, contents of undefined fields, faults of trace events).
- 45 object operators (stages 7 to 10), among them those that set rounding, precision, inexact control and the trace mode. Until then the tests load these modes. Faults of the process and processor level stop the processor until stages 9 and 10.
- `run_coverage.sh` is still the template and does not work for this chip.
