# Report: intel_43202

**The processor bus exists in RTL (stage 2 of the [joint plan](../../intel_43201/plans/implementation_plan.md)): the bus master of the 43202 and the bus monitor of the 43201. The rest of the chip does not exist yet. No outside source was available to check the bus against; its partner, the 43204, is from this project.**

## Results

Command: `scripts/run_all.sh` (under two minutes on four CPUs). Tools: Verilator 5.020, Yosys 0.33, z3 4.8.12, not the project's Docker image.

| Check | Result |
| --- | --- |
| Tables | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and block testbench |
| Block test, seeds 43202 to 43204 | About 45,000 accesses and 3.3 million checks a seed, 0 failures |
| System test with 43204s, 43205s and pads, seeds 43202 and 43203 | About 5.6 million checks a seed, 0 failures |
| Formal, prove and cover | Pass |
| Synthesis, Yosys generic | Bus master 1,085 cells, monitor 143. No latches, no signal with two drivers |

## What the tests cover

- **Block test.** A slave model written from the data sheet checks every pin in every bus state and puts noise on ICS and ACD wherever they mean nothing. Covered: all six lengths, stretching, overlapped writes, cancelled accesses, bus errors, read-modify-writes with other requests in between, messages at any time and CLR/ at any time. The test fails if a case does not occur.
- **System test.** The joint test of the 43204 runs with these blocks in place of its three processor models: 12 pairs of 43204s, four 43205s, error reports, a lost bus, a lost module and a married pair. Processors also issue accesses without a pause and cancel some of them. Inputs of the 43204s are valid only around their clock edge.
- **Proofs.** For any requests and any slave: the pins follow the state diagram of the data sheet; ACD is never driven by both sides; every accepted request ends exactly once; the address, the length and each byte arrive unchanged; nothing comes between the halves of a read-modify-write; no access follows an overlapped bus error; no message is missed or invented.

## Planted faults

36 faults, one at a time, against the block test and the proofs. Two were missed by both at first: a cancelled access that also reported a bus error, and a request accepted during CLR/. Checks for both were added. Now all 36 are found, 2 of them by the proofs alone.

## Limits

- What a slave does after CLR/ in the middle of an access is not documented (B32). The system test uses Clear PU only while the processor is idle.
- The pads of the 43202 come in stage 11. Until then BOUT is checked only against Table 4 of the data sheet.
- `run_coverage.sh` is still the template and does not work for this chip.
