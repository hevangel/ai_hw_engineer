# Implementation Plan: intel_43202

The 43202 is built together with the 43201 under one [joint plan](../../intel_43201/plans/implementation_plan.md). It holds the split between the chips, the decisions, all stages, the outside evidence and the risks. **Status: done up to stage 7, the rest planned.**

Modules of this chip:

| Module | Content | Stage |
| --- | --- | --- |
| `intel_43202_bus` | Processor bus master | 2 |
| `intel_43202_address` | Object addressing, caches, checks | 3 |
| `intel_43202_alu` | Character, ordinal and integer operators | 4 |
| `intel_43202_context` | Context registers and operand stack | 4 |
| `intel_43202_execute` | Takes the microinstructions and starts the other units | 4, 6, 7 |
| `intel_43202_fpu` | Floating point | 5 |
| Timers | System and service timer, driven by PCLK/ | 10 |
| `intel_43202` | Pads, master and checker | 11 |

The object operators themselves are microprograms in the 43201.
