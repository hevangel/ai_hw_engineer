# Formal Plan: iAPX 432 General Data Processor (43201 and 43202)

**Status: the properties of stages 1 to 7 are proved, the rest is planned.** This covers both chips. Each property set gets a cover task that shows its cases can be reached. The stages are those of the [implementation plan](implementation_plan.md).

| Property | Block | Stage |
| --- | --- | --- |
| The bits used by an instruction equal the sum of its fields; the next one starts right behind | Decoder | 1 |
| The result does not depend on how the stream was divided into words | Decoder, fetch | 1 |
| Every access ends once: complete, cancelled or with a bus error. ACD is not driven while a slave may drive it | Bus | 2 |
| No access leaves the chip outside the length of its segment or without the right it needs | Address | 3, 7 |
| A flushed entry is never used again | Address | 3 |
| Integer results and faults for all operands; multiplication, division and remainder by steps, with the definition of the product and quotient | ALU | 4 |
| Nothing is stored by an instruction that faults before its operation. A Domain Error restores SP and the top register, other faults leave them for the handler. A new context or stack pointer starts with an empty top register | Context | 4, 6, 7 |
| After a fault the operator's ID is sent and the fault microprogram starts, from every state; after class 3 nothing is sent. COND, and only COND, starts the trace microprogram of the operator | Sequencer | 6, 7 |
| Every step of the microprogram leads to a defined step (checked by `gen_microcode.py`, which follows every path), and every wait has an exit | Sequencer | 4, 6 to 10 |
| Every floating-point step for all operands: refused operands, comparisons, alignment and sum, digits of product, quotient, remainder and root, rounding, faults and exceptional results. Every operation ends | FPU | 5 |

The object operators are too long for useful proofs of their results. Simulation covers them, and the sequencer properties cover their control flow. A property that only passes to a limited depth is reported as such.

Proofs use `smtbmc` with z3, with the Yosys rules of the [43205 plan](../../intel_43205/plans/implementation_plan.md#decisions).
