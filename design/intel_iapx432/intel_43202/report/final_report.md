# Report: intel_43202

**The processor bus, the address unit, the context registers and the integer arithmetic unit exist in RTL (stages 2 to 4 of the [joint plan](../../intel_43201/plans/implementation_plan.md)). With the 43201 they run integer programs; see the [43201 report](../../intel_43201/report/final_report.md) for those tests. Floating point, object operators, timers and pads do not exist yet. No outside source was available to check the bus against; its partner, the 43204, is from this project. Object addressing agrees with the AdaPX emulator, which was written from the same manual. No real Release 3.2 code was available.**

## Results

Command: `scripts/run_all.sh` (about two minutes on four CPUs). Tools: Verilator 5.020, Yosys 0.33, z3 4.8.12, not the project's Docker image.

| Check | Result |
| --- | --- |
| Tables | 0 errors |
| Lint, Verilator `-Wall` | Clean, RTL and block testbenches |
| Bus block test, seeds 43202 to 43204 | About 45,000 accesses and 3.3 million checks a seed, 0 failures |
| System test with 43204s, 43205s and pads, seeds 43202 and 43203 | About 5.6 million checks a seed, 0 failures |
| Address unit, 6 runs: 8 and 4, 3 and 2, or 1 and 1 cache entries | About 100,000 operations and 1.2 to 1.4 million checks a run, 0 failures |
| Address unit through the bus master, 1 run | About 100,000 operations and 3.2 million checks, 0 failures |
| Arithmetic unit, seeds 43202 to 43204 | 149,938 cases a seed, 0 failures |
| Formal, prove and cover | Pass |
| Synthesis, Yosys generic | Bus master 1,086 cells, monitor 143, address unit 16,754 with its caches, arithmetic unit 6,526, context 1,506, rest of the execution block 5,128. No latches, no signal with two drivers |

## What the tests cover

- **Bus block test.** A slave model written from the data sheet checks every pin in every bus state and puts noise on ICS and ACD wherever they mean nothing. Covered: all six lengths, stretching, overlapped writes, cancelled accesses, bus errors, read-modify-writes with other requests in between, messages at any time and CLR/ at any time. The test fails if a case does not occur.
- **System test.** The joint test of the 43204 runs with these blocks in place of its three processor models: 12 pairs of 43204s, four 43205s, error reports, a lost bus, a lost module and a married pair. Processors also issue accesses without a pause and cancel some of them. Inputs of the 43204s are valid only around their clock edge.
- **Bus proofs.** For any requests and any slave: the pins follow the state diagram of the data sheet; ACD is never driven by both sides; every accepted request ends exactly once; the address, the length and each byte arrive unchanged; nothing comes between the halves of a read-modify-write; no access follows an overlapped bus error; no message is missed or invented.

- **Address unit test.** The reference model [`gdp_address.py`](../scripts/gdp_address.py) was written from the manual before the RTL. It gives the result, the fault with its selector and displacement, and every bus access of random operations on random directories, tables and refinements. Descriptors change in memory with and without a flush, so an entry kept too long or too briefly shows up as a wrong access. The run fails if one of 39 listed fault codes or 13 listed events (hits, misses, stale entries, marks) never happens.
- **Address unit proofs.** For any operations, any memory contents and any answers, for any length of time: no access leaves the part, object, table or directory it belongs to; none is made without its right; each waits for the previous answer; nothing but Accessed, Altered and Copied is ever changed in a descriptor. The proofs use caches of one entry and take the contents of registers and descriptors as given; that these are loaded correctly is shown by simulation only.
- **Cache proofs.** For four entries and for one: a flushed entry is never found again, what is found is what was loaded, and the least recently used entry goes first.

- **Arithmetic unit test.** Every integer operator with corner values and random values. The expected results come from [`gdp_model.py`](../scripts/gdp_model.py), exact integer arithmetic that also agrees with AdaPX. Every operator must show exactly the faults that the fault table lists, apart from the conversion of ledger B10.
- **Arithmetic unit proofs.** For all operands: results and faults of every operator except multiplication, division and remainder, for which only the number of steps is proved. Their results rest on the simulation.
- **Context proofs.** For any operations and answers: every stack access lies inside the context, a fault brings back SP and the top register, and nothing is stored by an instruction that faults before its operation.

## Comparison with AdaPX

`python3 scripts/check_address.py PATH/libadapx.so 2500` runs 10,000 random move instructions with every form of data reference in AdaPX and in the model. It is not part of `run_all.sh`, because AdaPX is built outside the repository. Result on 2026-12-25: no unexplained difference.

| Outcome | Cases |
| --- | --- |
| No fault: same memory and stack pointer | 1,023 |
| Interconnect move that passes all checks | 589 |
| Same fault code, selector and displacement | 4,933 |
| Fault in both, but AdaPX gives no code | 3,269 |
| Known differences, below | 186 |

- For a faulty object table AdaPX reports 0201 (177 cases); the model reports 008D, 008F, 405F or C041, because p.12-15 has segment names for the directory and the table cache.
- AdaPX ignores the processor type of a refinement (B34), so it goes on and reports a later fault instead of 8040 (9 cases).
- AdaPX does not set Accessed and Altered. These bits rest on the manual and B33 alone.
- Objects that reach beyond the 24-bit address space are left out, because AdaPX has less memory.

## Planted faults

36 faults, one at a time, against the block test and the proofs. Two were missed by both at first: a cancelled access that also reported a bus error, and a request accepted during CLR/. Checks for both were added. Now all 36 are found, 2 of them by the proofs alone.

38 faults in the address unit, against its test: 32 were found at first. For four of the other six the random cases missed a boundary; they were added, and a proof property that could never fail was corrected on the way. 36 are now found. The last two change nothing that can be observed: a missing access part is also recognized by its length, and the second half of a read-modify-write finds the bits already set by the first. The proofs were run against faults 1 to 16, which remove or weaken checks of access; they find 15. The other one refuses legal accesses, which is no violation. All 9 faults in the cache are found by its proofs.

Faults in the blocks of stage 4 are listed in the [43201 report](../../intel_43201/report/final_report.md#planted-faults).

## Limits

- Dropping cache entries when the processor itself changes a descriptor is up to the microprograms of stages 6 to 10.
- What a slave does after CLR/ in the middle of an access is not documented (B32). The system test uses Clear PU only while the processor is idle.
- The pads of the 43202 come in stage 11. Until then BOUT is checked only against Table 4 of the data sheet.
- `run_coverage.sh` is still the template and does not work for this chip.
