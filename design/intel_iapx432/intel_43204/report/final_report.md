# Report: intel_43204

**Partial. Stage 1 of the [plan](../plans/implementation_plan.md) is done: the address map and the register block. Everything else of the chip is missing. Nothing has been compared with an independent source.**

## Results

Command: `scripts/run_all.sh` (about half a minute on four CPUs). Tools: Verilator 5.020, Yosys 0.33, z3 4.8.12, not the project's Docker image.

| Check | Result |
| --- | --- |
| Tables | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and testbench |
| Simulation, address map | About 17 million checks (varies with the seed), 0 failures with seeds 1, 2 and 43204 |
| Simulation, registers | 750,434 checks, 0 failures with seeds 1, 2 and 43204 |
| Formal, prove | Both property sets pass |
| Formal, cover | All targets reached |
| Synthesis, Yosys generic | Address map 829 cells, registers 600. No latches, no signal with two drivers |

**Address map test.** Eight BIUs of one module see each access. The model knows which bus is up, spare or replaced, and finds the owner of each byte from that. It covers every interleave mode with every state of two bus pairs, all 512 offsets in a 512-byte block and all lengths.

**Address map proof.** It holds for all addresses, lengths, masks, ranges and legal bus states of four buses. Each byte in range has exactly one owner, except the case of J27. The bus address of each byte leads back to its own address, so no two addresses become one.

**Fault check.** 53 faults were put into copies of the RTL, one at a time: 25 in the address map and 28 in the registers. All are detected. Simulation misses one, a wrap from the top of the address space to its start, which the proof finds. The proofs alone miss 27, mostly exact register values they do not state.

## Found while building

- The first address map let only the answering BIU recognize an IPC access. Page 9-3 says that the BIUs on buses 0 and 2 both use the memory bus for it. The map now has a separate output for who answers.
- Yosys turned a case statement into a ROM, whose contents are free in the induction step, so a true property failed. The proof scripts now use `proc -norom`.

## Open

- J25: after INIT without redundancy, no BIU answers a processor ID read. No source confirms this.
- An independent oracle. The tests take field values from the transcribed tables, but the tables and the RTL come from the same manual.
