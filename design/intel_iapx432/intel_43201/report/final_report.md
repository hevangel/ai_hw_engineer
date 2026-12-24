# Report: intel_43201

**The instruction decoder and the fetch unit exist in RTL (stage 1 of the [joint plan](../plans/implementation_plan.md)). The bus monitor of stage 2 is covered by the [43202 report](../../intel_43202/report/final_report.md). Nothing executes instructions yet, and no real Release 3.2 code was available to run through the decoder.**

## Results

Command: `scripts/run_all.sh` (about one minute on four CPUs). Tools: Verilator 5.020, Yosys 0.33, z3 4.8.12, not the project's Docker image.

| Check | Result |
| --- | --- |
| Tables and generated decoding tables | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbench |
| Simulation, seeds 43201 to 43203 | About 157,000 instructions a seed, 0 failures |
| Formal, prove and cover | Field parser, decoder and fetch unit pass |
| Synthesis, Yosys generic | Fetch 1,247 cells, decoder 3,761 including the field parser (2,113) and tables (1,672). No latches, no signal with two drivers |

## What the simulation covers

`gen_decoder_vectors.py` writes about 500 instruction objects a seed with all 245 operator rows in every format, 64 times each with random references. The test fails if one of these cases never occurs: each of the 224 distinct operators, each of the 32 bit positions, each reference and indirect form, the longest instruction (272 bits), an object that ends inside an instruction, an undefined opcode, a bus error, a jump while a read is under way, and an instruction that has to wait.

Compared for each instruction: first bit, length, operator, operand sizes and places, branch reference and every part of the data references.

## What the proofs show

- **Division of the stream.** The meaning and length of a field never depend on bits behind it. Together with the rule that a field is taken only when all its bits are there, the result does not depend on how the stream arrives.
- **Fetch.** Any bit of the object appears at its place with its value, for every timing of memory and decoder, after a restart at any bit, and with an old answer still on its way. Reading never stops before the end of the object, and a bus error is reported only for the current stream.
- **Decoder.** The next instruction starts right behind the last one. A finished instruction is held until it is accepted.

The contents of the decoding tables are not proved. The simulation checks them.

## Planted faults

30 faults, one at a time. Simulation finds 26. The proofs of the fetch unit find the other four: an answer that arrives with a restart, bits after the end of the object, the limit of 65,536 bits, and a bus error from the old stream. The last two were missed at first; the proof was extended.

## Outside evidence

The expected values come from `gdp_encoder.py`, whose instructions the AdaPX emulator decodes to the same operators and lengths, with the same operand formats, except for the five opcodes of ledger A1. RTL and encoder both take the codes from the tables in `spec/`, so an error in a table would not be found here. The parts of the data references were not compared with AdaPX yet; that is planned for stage 3. The tables agree with two transcriptions by others (specification, section 6.1).

## Open

- Real Release 3.2 code: none found.
- A1 (five opcodes), A8 (fault for an undefined opcode), A9 (one reference for two operands).
- `run_coverage.sh` is still the template and does not work for this chip.
