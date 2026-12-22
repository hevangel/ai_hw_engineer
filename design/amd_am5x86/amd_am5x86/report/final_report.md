# Verification report: AMD Am5x86

Tools: Verilator 5.049, Yosys 0.33 (formal and synthesis also run with 0.72),
GNU binutils. Command: `scripts/run_all.sh`.

## Results

| Check | Result |
| --- | --- |
| Lint, `verilator --lint-only -Wall`, whole chip | PASS |
| Coherence, 30,000 operations, write-back at 4x | PASS: 16,191 checked reads, 465 HITM#, 619 line writes |
| Coherence, write-back at 3x | PASS: 16,370 checked reads, 490 HITM#, 625 line writes |
| Coherence, write-through at 4x | PASS: 16,552 checked reads, no HITM# |
| Coherence, write-back at 1x | PASS: 19,392 checked reads, 465 HITM# |
| Directed pin-level program, both cache modes at 4x and 3x | PASS, 13 SMM entries write-back, 12 write-through |
| Clock multiplier: one loop from the cache | 5,030 CLK at 4x, 6,703 CLK at 3x, one bus cycle |
| Bounded formal checks, controller (8) and bus (14) | PASS, 7 covers reached |
| Yosys synthesis of controller and bus unit | PASS, no latches, `check -assert` clean |
| Linux 1.2.13, write-back 4x | PASS: 23,486,464 CLK, 22,936 snoops, 329 HITM# |
| Linux 1.2.13, write-through 4x | PASS: 24,420,352 CLK, 23,848 snoops, no HITM# |

The 486 reference needs 77,463,552 clocks for the same boot. That comparison
mixes the clock multiplier and the cache with a different test bus, and is not
a statement about real chips.

## Can the tests fail?

Six faults were put into the controller and bus unit one at a time. The
coherence test caught five. The sixth, installing a line that was snooped while
it was being filled, passed: the snoop still reaches the line afterwards, so
memory stays coherent. The RTL follows the data sheet (section 4.8.10) there,
but no test checks that rule by itself.

## Defects found during this work

All were found by the design's own tests before release:

- Copy-back data was not driven during a WBINVD scan.
- LOCK# was low in a snoop write-back that came before the locked sequence.
- With the clock multiplier, SMIACT# could return high for less than one CLK
  between two SMM entries, so external logic would miss it (see A11).

## Regressions of designs that share the core

`I486_ENHANCED` is off for all of them.

| Check | Result |
| --- | --- |
| 386 capture replay, physical 386EX vectors | PASS, 1,758,690 cases in 941 files, 0 failures |
| 386 lint, LOADALL and directed review benches | PASS |
| 386 divider and ALU proofs and covers (SymbiYosys) | PASS |
| 486 reference simulation and variant ROMs (i486SX, Am486DX, i486DX A-step) | PASS |
| Am486DX package test | PASS |
| Linux 1.2.13, 386 and 486 | PASS, 83,279,872 and 77,463,552 clocks, unchanged |

Not rerun: the 386 original-software lockstep suite (it needs a Bochs build)
and the 486 Bochs BIOS and FreeDOS boots (they need external images).

The shared core did not parse in Yosys 0.33 or 0.72 because of an existing
`return {…}` statement; it was replaced by an equivalent assignment.

## Limits

- Synthesis is complete only for the new cache controller and bus unit. The
  controller stops at coarse cells with the arrays kept as memories. Yosys
  0.72 reads and elaborates the whole chip, `amd_am5x86` included, but its
  WebAssembly build had not finished converting the shared core after more
  than fifteen minutes, so there is no whole-chip netlist or cell count. Yosys
  0.33 cannot read the shared core. No timing was analysed.
- The formal checks are bounded and abstract the cache array.
- No code coverage was collected.
- Instruction timing is not that of AMD silicon. See
  [what is not modelled](../spec/spec.md#not-modelled).
- The reference for SMM is documentation and 86Box source, not a real chip.
