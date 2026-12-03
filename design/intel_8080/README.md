# Intel 8080: eight-bit microprocessor

**First introduced: 1974.** Intel's [manufacturer
history](https://www.intel.com/content/www/us/en/newsroom/news/50-years-ago-the-influential-intel-8080.html)
dates its launch to 1974. Month-level accounts distinguish announcement and
release; this entry makes only the supported year-level claim.

The 8080 powered the MITS Altair 8800 and helped establish general-purpose
microcomputing. Its wider address space and external stack removed major
8008 constraints; its software architecture also influenced later Intel
processors. These historical connections are described in Intel's history.

This design starts with the repository's verified Am9080 controller and
adapts the ALU and independent verification to Intel behavior. The target is
all 256 opcodes (including the 12 undocumented aliases) with a functional ready/valid memory/I/O bus,
including interrupts, HOLD and HALT. A second top, `intel_8080_native`,
wraps the same core with a machine-cycle and T-state sequencer and 8080 pins
(SYNC, DBIN, WR_n, READY, HOLD/HLDA, INT/INTE, status word). Physical-chip
equivalence is not claimed. ANA/ANI uses Intel's operand-dependent AC,
which differs from both AMD Am9080 and Intel 8085.

Status (issue #319): both tops pass lint, formal proof/cover, exhaustive ALU,
the 8,192-case 256-opcode oracle sweep, directed bus-order tests (aliases,
XTHL order, injected XTHL, HALT 8Ah, interrupt-supplied operand status 03h,
reset retention), native T-state tests, TST8080, 8080PRE, CPUTEST, mutation and
negative controls, UVM and synthesis. The functional top passed all 25 groups
of 8080EXM.COM via `scripts/run_exerciser.sh`. Its 2,919,050,698 retirements,
2,784 checkpoints and complete console transcript matched the pinned oracle.
The physical-chip trace gate, CP/M and 8K BASIC
system boots, and a Space Invaders native-timing variant are open;
`system/altair_8800` (including its 4K BASIC boot) and `system/space_invaders`
instantiate the functional top `intel_8080`, not `intel_8080_native`. Timing
claims are consistent with the Intel datasheet tables and the emulator oracle;
no physical-chip trace backs them. Observed counts and the #289 disposition are in the report.

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Primary sources, independent oracle and software provenance](references/README.md)
- [Machine cycle and T-state table](spec/timing_table.md)
- [Verification report and remaining work](report/final_report.md)

Run in the project's hardware-tool environment:

```sh
sh design/intel_8080/scripts/run_all.sh
sh design/intel_8080/scripts/run_exerciser.sh           # 8080EXM.COM, 44 min on the follow-up host
I8080_LONG=1 sh design/intel_8080/scripts/run_all.sh    # includes 8080EXM.COM
```
