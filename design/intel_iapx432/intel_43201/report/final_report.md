# Report: intel_43201

**Programs of integer operators and branches run on the RTL blocks of the 43201 and 43202 together (stage 4 of the [joint plan](../plans/implementation_plan.md)). 134 of 224 operators work, in one context that the test loads. After a fault the processor stops. No real Release 3.2 code was available. The bus monitor is covered by the [43202 report](../../intel_43202/report/final_report.md).**

## Results

Command: `scripts/run_all.sh` (under two minutes on four CPUs). Tools: Verilator 5.020, Yosys 0.33, z3 4.8.12, not the project's Docker image.

| Check | Result |
| --- | --- |
| Tables, generated decoding tables, microprogram ROM | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbenches |
| Decoder, seeds 43201 to 43203 | About 157,000 instructions a seed, 0 failures |
| Programs, 8 object and 4 table cache entries, seeds 43201 to 43203 | About 750 programs, 40,000 instructions and 1.3 to 1.4 million checks a seed, 0 failures |
| Programs, 2 and 1 cache entries, seed 43201 | 782 programs, 40,173 instructions, 1.4 million checks, 0 failures |
| Formal, prove and cover | Field parser, decoder, fetch unit and sequencer pass |
| Synthesis, Yosys generic | Fetch 1,267 cells, decoder 3,761 including the field parser (2,111) and tables (1,673), sequencer 2,206 including the ROM (619). `intel_gdp_core` is checked as connections between finished blocks. No latches, no signal with two drivers |

## What the simulation covers

`gen_decoder_vectors.py` writes about 500 instruction objects a seed with all 245 operator rows in every format, 64 times each with random references. The test fails if one of these cases never occurs: each of the 224 distinct operators, each of the 32 bit positions, each reference and indirect form, the longest instruction (272 bits), an object that ends inside an instruction, an undefined opcode, a bus error, a jump while a read is under way, and an instruction that has to wait.

Compared for each instruction: first bit, length, operator, operand sizes and places, branch reference and every part of the data references.

**Programs.** `gen_program_vectors.py` writes random programs of 134 operators with every operand form, loops, forward and backward branches, and faults at every place where one can occur. After each instruction the test compares IP, SP, the top of the stack register, and every bus access in order with address, length, access code and data. After a fault it compares the code, selector and displacement, and that both pointers are back. The run fails if a listed case never occurs.

Six programs are written by hand and have answers known from elsewhere: a sum, a bubble sort, Fibonacci numbers up to the overflow, a greatest common divisor as a subroutine, an expression on the operand stack, and a CRC-32 compared with zlib.

## What the proofs show

- **Division of the stream.** The meaning and length of a field never depend on bits behind it. Together with the rule that a field is taken only when all its bits are there, the result does not depend on how the stream arrives.
- **Fetch.** Any bit of the object appears at its place with its value, for every timing of memory and decoder, after a restart at any bit, and with an old answer still on its way. Reading never stops before the end of the object, and a bus error is reported only for the current stream.
- **Decoder.** The next instruction starts right behind the last one. A finished instruction is held until it is accepted.

- **Sequencer.** For any instruction and any answers: a microinstruction starts only when the 43202 is ready and has as many words as the table says; every wait ends when the 43202 becomes ready; after a fault nothing is sent until there is a new instruction pointer. The proof takes from `gen_microcode.py` that the ROM holds only defined microinstructions.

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

## Outside evidence

**Decoder.** The expected values come from `gdp_encoder.py`, whose instructions the AdaPX emulator decodes to the same operators and lengths, with the same operand formats, except for the five opcodes of ledger A1. RTL and encoder both take the codes from the tables in `spec/`, so an error in a table would not be found here. The tables agree with two transcriptions by others (specification, section 6.1).

**Programs.** `python3 scripts/check_programs.py PATH/libadapx.so 50000` runs the same kind of random programs in AdaPX and in the reference model `gdp_core.py`, one instruction at a time. It compares both pointers, the stack, all memory and the fault code. Result on 2026-12-25 for 200,349 instructions: no unexplained difference. Explained ones:

| Difference | Instructions |
| --- | --- |
| Pop below the first stack element: AdaPX faults, the model does not (B35) | 224 |
| Fault in both, but AdaPX gives no code | 143 |
| Index shared by operands of different length: AdaPX scales it twice (A9) | 164 |
| 0020 together with a stack fault: AdaPX reports the stack fault (B35) | 25 |
| Stack overflow or 0020: AdaPX leaves the pops out of the SP it reports | 36 |
| Undefined opcode (A8) | 2 |

In 153 more cases an operand overlapped the running context, which the manual does not define. AdaPX comes from the same manual, so this agreement does not show that the manual was understood correctly.

## Open

- Real Release 3.2 code: none found.
- A1 (five opcodes), A8 (fault for an undefined opcode), A9 (one reference for two operands), and B35 and B36 of the 43202 (limits of the stack and the instruction pointer).
- 90 operators: floating point (stage 5) and the object operators (stages 6 to 10). Faults only stop the processor until stage 6.
- `run_coverage.sh` is still the template and does not work for this chip.
