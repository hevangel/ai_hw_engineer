# Report: intel_43205

**Partial. Four blocks exist: error correction, address mapping, registers and refresh. They are not connected in a top level, and there is no working MCU.** No command sequencing, storage bus cycles, memory bus or error reporting have been built.

## Results

Command: `scripts/run_all.sh` (about 15 seconds).

| Check | Result |
| --- | --- |
| Tables | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbench |
| Simulation, array blocks | About 440,000 checks (varies with the seed), 0 failures |
| Simulation, registers | 930,803 checks, 0 failures |
| Simulation, refresh | 310,640 checks, 0 failures |
| Formal, prove | All four blocks pass |
| Formal, cover | 16 of 16 targets reached |
| Synthesis, Yosys generic | ECC 506 cells, address map 170, registers 870, refresh 242, no latches |

Fault check, stage 1: nine faults were put into copies of the RTL one at a time. Simulation caught all nine. The proofs caught six; the other three (range end, start address, partial type polarity) still give each word its own address, which is all the address property claims.

Fault check, stage 2: 16 faults, one at a time. Simulation caught all 16. The proofs caught six; the others concern exact values that the properties do not state.

Fault check, stage 3: 15 faults. The first run missed three, which showed gaps in the checks: loading the timer at Clear Memory, a request during a running cycle, and a register write during a cycle. With checks added, all 15 are detected (two make the simulation run into its time limit). The proofs caught 13.

## Found while building

Page C-4 says that Interchange clears the permanent bit of the error log. Pages 7-14, 10-3 and 10-7 say that it sets it. The RTL follows the majority (K15).

## Tools

Verilator 5.020, Yosys 0.33, SymbiYosys tag `yosys-0.33`, z3 4.8.12, from Ubuntu packages and the SymbiYosys repository. **The project's Docker image, with newer pinned versions and xezim, was not used**, so the scripts still need a run there.

## Limits

- Expected results come from the same manual as the RTL. See the [test plan](../plans/testplan.md).
- Check bit polarity is unknown (K3), so stored check bits may be inverted compared with the chip. Correction is the same either way.
