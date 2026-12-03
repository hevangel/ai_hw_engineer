# Intel 8086

**First introduced: 1978. Status: complete documented instruction set and native digital chip interface.**

Intel dates the 8086's introduction to June 8, 1978 in its [manufacturer history](https://timeline.intel.com/1978/the-beginning-of-a-legend%3A-the-8086). Its 16-bit architecture and segmented 20-bit address space established x86. The later 8088 brought that architecture to the IBM PC; this design targets the original 8086.

`intel_8086_chip` combines the execution unit with a six-byte prefetch queue, minimum/maximum-mode bus phases, READY waits, interrupts, LOCK and HOLD/RQ/GT arbitration. `intel_8086` is also available as a functional transaction interface. This folder contains the chip and its verification environment. Native pins use explicit output enables; electrical delays and original EU clock-for-clock timing are outside the RTL contract.

- [Specification, interfaces and assumptions](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Verification plan](plans/verification_plan.md)
- [Results, corrections and limits](report/final_report.md)
- [Complete encoding/evidence ledger](report/encoding_coverage.md)
- [Physical-chip reference provenance](references/README.md)
- [Original historical software regressions](tb/software/README.md)

Technical authority: Intel's [8086 Family User's Manual, October 1979](https://www.inf.pucrs.br/~calazans/undergrad/orgcomp_EC/mat_microproc/intel-8086_family_Users_Manual.pdf), also [archived by Bitsavers](https://bitsavers.org/components/intel/8086/9800722-03_The_8086_Family_Users_Manual_Oct79.pdf), and the [Intel 8086 datasheet](https://www.inf.pucrs.br/calazans/undergrad/orgcomp_EC/mat_microproc/intel-8086_datasheet.pdf). Independent instruction expectations come from [SingleStepTests/8086](https://github.com/SingleStepTests/8086), captured on a physical Intel P80C86A-2. Original Microsoft DEBUG.COM supplies an unchanged application regression with trap-based single stepping.

Run from the repository root inside the tool image:

```sh
sh design/intel_8086_8088/intel_8086/scripts/run_all.sh
```

The first run downloads pinned, integrity-checked references to ignored `work/`. The report distinguishes documented behavior, supported extensions, finite verification evidence and timing/electrical limits; it does not claim exhaustive silicon equivalence.

## XT coprocessor integration

The execution core also exports the captured ESC ModR/M byte, ESC instruction
physical address and WAIT state for the [XT/8087 platform](../../../system/ibm_pc_xt_5160/README.md).
These observation outputs do not change native CPU instruction or bus behavior.

For the original-software regression alone, including unchanged DEBUG.COM
through the execution unit and both native bus modes:

```sh
sh design/intel_8086_8088/intel_8086/scripts/run_software.sh
```

The current RTL passed this software flow and the complete verification
flow on October 18, 2026; see the
[verification report](report/final_report.md#current-historical-software-rerun).


## Back-to-back bus cycles (issue 320)

The BIU selects the next transfer at T4 as well as from IDLE, so continuous no-wait CODE fetch starts a new T1 every four clocks (was five) in both modes. The EU request completing at T4 is never re-accepted; EU-to-EU transfers keep one IDLE clock. Evidence: pin-level spacing checker in the native tests, formal ownership/scoreboard properties and covers, a randomized requester sweep (`scripts/run_biu_tb.sh`), mutation controls (`scripts/run_mutations.sh`, report in `intel_8086/report/mutation_report.md`) and a BIU-level benchmark (`intel_8086/report/biu_benchmark.md`). All are in `scripts/run_all.sh`. This is a bus-bubble fix, not a cycle-accurate CPU and not an overall 25 percent speedup. UVM (xezim) steps were not run in the sandbox. See the spec section "Back-to-back bus cycles" and the verification report for limits.

## EU request handshake (issue 322)

The shared EU now publishes the next distinct bus request on a lookahead channel (`bus_next_*`, accepted once through `eu_next_accept_o`) so the BIU can start it directly from T4. Only requests the EU can fully determine before T4 are offered: the second half of an odd-address word, every independent intra-instruction pair (see the 8086 spec) and, on the 8088 only, the second interrupt acknowledge. Those pairs go from 7 to 4 clocks between T1s; all other EU-to-EU pairs (for example MOVS read then write, stack pushes) are unchanged and still pass through IDLE or a CODE fill. No whole-program speedup is claimed. The level request, 8088 word split, LOCK, arbitration, HALT, READY/Tw and flush behavior are preserved. Details: each chip's `spec/spec.md`; numbers: `intel_8086/report/biu_benchmark.md` (native section). Formal, mutation (new `chain_*` mutants) and the BIU sweep cover the handshake; UVM (xezim) was not run.

## PR 324 review fixes

The BIU handshake review is closed: the vacuous assertion is gone; the 8086 keeps two idle clocks between INTA cycles; the BIU sweep and mutations simulate chained requests in HOLD and RQ/GT windows; joint EU + BIU bounded formal (`formal/intel_8086_joint.sby`, `JOINT_TASKS` selects a subset) checks request, cycle and response association; the sweep EU model withdraws and changes offers; every independent intra-instruction EU pair is offered early. See the verification plan and report.

## Roadmap ownership

Chip member: [ai_engineer#270](https://github.com/hevangel/ai_engineer/issues/270); canonical parent [#22](https://github.com/hevangel/ai_engineer/issues/22). Multiple models of the same chip use this one member issue.
