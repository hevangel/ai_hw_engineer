# Report: intel_43205

**Partial. Two combinational blocks exist: error correction and address mapping. There is no working MCU.** No registers, refresh, storage bus cycles, memory bus or error reporting have been built.

## Results

Command: `scripts/run_all.sh` (about 4 seconds).

| Check | Result |
| --- | --- |
| Tables | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbench |
| Simulation | 440,486 checks, 0 failures |
| Formal, prove | ECC and address map pass |
| Formal, cover | 5 of 5 targets reached |
| Synthesis, Yosys generic | ECC 506 cells, address map 170 cells, no latches |

Fault check: nine faults were put into copies of the RTL one at a time. Simulation caught all nine. The proofs caught six; the other three (range end, start address, partial type polarity) still give each word its own address, which is all the address property claims.

## Tools

Verilator 5.020, Yosys 0.33, SymbiYosys tag `yosys-0.33`, z3 4.8.12, from Ubuntu packages and the SymbiYosys repository. **The project's Docker image, with newer pinned versions and xezim, was not used**, so the scripts still need a run there.

## Limits

- Expected results come from the same manual as the RTL. See the [test plan](../plans/testplan.md).
- Check bit polarity is unknown (K3), so stored check bits may be inverted compared with the chip. Correction is the same either way.
