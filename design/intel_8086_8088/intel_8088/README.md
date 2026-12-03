# Intel 8088

**First introduced: 1979. Status: complete documented architecture on the shared 8086 execution unit, with a native four-byte byte-fetch BIU, 8-bit bus pins and independent physical-8088 tests.**

Intel introduced the 8088 on **June 1, 1979** per its [Microprocessor Quick Reference Guide](https://www.intel.com/content/www/us/en/newsroom/resources/microprocessor-quick-reference-guide.html). Designed at Intel's Haifa laboratory as a lower-cost variant of the 8086, it keeps the 16-bit architecture and one-megabyte addressing but moves the data path to eight bits and shortens the prefetch queue from six bytes to four with an adapted refill rule ([Intel 8088 overview](https://en.wikipedia.org/wiki/Intel_8088), sourcing the Intel *iAPX 86,88 User's Manual*). As the CPU of the IBM PC 5150 (1981, 4.77 MHz) and XT 5160 it carried x86 into mass use.

`intel_8088_chip` is the shared 8086 execution unit (referenced from [intel_8086](../intel_8086/README.md), never duplicated) behind a native BIU: four-byte queue filled one byte per cycle whenever a byte is free, byte-only bus cycles where every 16-bit transaction is two ascending cycles completing as one transfer, non-multiplexed A8–A15, the reversed IO/M polarity, SS0 on pin 34 in place of BHE/S7, READY waits, and 8086-family HOLD/HLDA and RQ/GT arbitration. Native pins use explicit output enables; electrical delays, original EU clock-for-clock timing and the physical 4.77 MHz environment are outside the RTL contract.

- [Specification, interfaces and assumptions](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Verification plan](plans/verification_plan.md)
- [Results, corrections and limits](report/final_report.md)
- [Original historical software regressions](tb/software/README.md)
- Shared EU evidence: [8086 specification](../intel_8086/spec/spec.md), [encoding ledger](../intel_8086/report/encoding_coverage.md), [physical-chip reference provenance](../intel_8086/references/README.md)

Technical authority: the [Intel 8088/8088-2 datasheet](https://www.limpulsion.fr/upload/docs/80882.PDF) ([mirror](https://www.100y.com.tw/pdf_file/34-INTEL-8088,8088-2.pdf)), the [iAPX 86/88, 186/188 User's Manual — Hardware Reference](https://ardent-tool.com/CPU/docs/Intel/808x/manuals/210912-001.pdf) and the [8086 Family User's Manual, October 1979](https://bitsavers.org/components/intel/8086/9800722-03_The_8086_Family_Users_Manual_Oct79.pdf) for the shared architecture; Ken Shirriff's die-level [8088 prefetch circuitry article](http://www.righto.com/2024/03/8088-prefetch-circuitry.html) for the physical queue. Independent instruction expectations come from the [SingleStepTests/8088](https://github.com/SingleStepTests/8088) corpus captured on a physical AMD D8088 (NMOS, 1982); unchanged Microsoft DEBUG.COM supplies the original-software regression.

Run from the repository root inside the tool image:

```sh
sh design/intel_8086_8088/intel_8088/scripts/run_all.sh
```

The first run downloads pinned, integrity-checked references (physical-8088 vectors and DEBUG.COM) to ignored `work/`. The report distinguishes documented behavior, finite verification evidence and timing/electrical limits; it does not claim exhaustive silicon equivalence.

## Back-to-back bus cycles (issue 320)

The BIU selects the next transfer at T4 as well as from IDLE, so continuous no-wait CODE fetch starts a new T1 every four clocks (was five) in both modes. The EU request completing at T4 is never re-accepted; EU-to-EU transfers keep one IDLE clock. Evidence: pin-level spacing checker in the native tests, formal ownership/scoreboard properties and covers, a randomized requester sweep (`scripts/run_biu_tb.sh`), mutation controls (`scripts/run_mutations.sh`, report in `intel_8086/report/mutation_report.md`) and a BIU-level benchmark (`intel_8086/report/biu_benchmark.md`). All are in `scripts/run_all.sh`. This is a bus-bubble fix, not a cycle-accurate CPU and not an overall 25 percent speedup. UVM (xezim) steps were not run in the sandbox. See the spec section "Back-to-back bus cycles" and the verification report for limits.

## EU request handshake (issue 322)

The shared EU now publishes the next distinct bus request on a lookahead channel (`bus_next_*`, accepted once through `eu_next_accept_o`) so the BIU can start it directly from T4. Only requests the EU can fully determine before T4 are offered: the second half of an odd-address word, every independent intra-instruction pair (see the 8086 spec) and, on the 8088 only, the second interrupt acknowledge. Those pairs go from 7 to 4 clocks between T1s; all other EU-to-EU pairs (for example MOVS read then write, stack pushes) are unchanged and still pass through IDLE or a CODE fill. No whole-program speedup is claimed. The level request, 8088 word split, LOCK, arbitration, HALT, READY/Tw and flush behavior are preserved. Details: each chip's `spec/spec.md`; numbers: `intel_8086/report/biu_benchmark.md` (native section). Formal, mutation (new `chain_*` mutants) and the BIU sweep cover the handshake; UVM (xezim) was not run.

## PR 324 review fixes

The BIU handshake review is closed: the vacuous assertion is gone; the 8086 keeps two idle clocks between INTA cycles; the BIU sweep and mutations simulate chained requests in HOLD and RQ/GT windows; joint EU + BIU bounded formal (`formal/intel_8088_joint.sby`, `JOINT_TASKS` selects a subset) checks request, cycle and response association; the sweep EU model withdraws and changes offers; every independent intra-instruction EU pair is offered early. See the verification plan and report.

## Roadmap ownership

Chip member: [ai_engineer#271](https://github.com/hevangel/ai_engineer/issues/271); the family grouping lives in the [family README](../README.md). Multiple models of the same chip use this one member issue; the AMD 8088 alternative is tracked separately as [ai_engineer#220](https://github.com/hevangel/ai_engineer/issues/220).
