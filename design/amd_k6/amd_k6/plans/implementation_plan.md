# AMD-K6 implementation plan

The core is new RTL. It shares no core RTL with the K5: the scheduler, decoders,
caches, load and store path, x87 timing and microcode differ in structure.
Test programs, the PC board and the reference comparisons of the K5 are reused.
These were not derived from the K5's RTL.

**State:** steps 1 to 4 and 5a to 5c are done. Results are in the [report](../report/final_report.md).

| Step | Content | Done when |
| --- | --- | --- |
| 1 | Package, operation format, predecode, short, long and vector decoders | Every opcode of DS tables 10 to 12 decodes to the printed type and operations |
| 2 | Scheduler with renaming, units X and Y, branch unit | Proofs of issue, renaming and in-order retirement; OPT table 2 clock by clock |
| 3 | Sectored caches, TLBs, load and store units, store queue | Random programs with paging and self-modifying code match Unicorn |
| 4 | Bus unit and pins | Proof against DS figure 44; the K5's bus monitor adapted to DS ch. 6 |
| 5a | Sequencer, ROM and its assembler, special registers, segment checks, fault handlers; all integer instructions, strings, I/O, LOCK; far jumps, interrupts and exceptions of real mode | Random programs match Unicorn in real mode and in flat 32-bit code; each fault leaves no trace |
| 5b | Protected mode: descriptors, gates, privilege changes, exceptions with error codes, paging registers | Inherited rules of these parts; protection cases of `design/i486_reference` |
| 5c | Tasks, V86 mode with VME and PVI | As 5b |
| 5d | SMM, debug, MSRs, CPUID, interrupts, INIT, FLUSH#, STPCLK#, halt; the top `k6.sv` | As 5b, and DS ch. 3, 7, 10, 12 on the pins |
| 6 | x87 | Random programs, masked and unmasked, match the host |
| 7 | MMX | Random programs match the host, also mixed with x87 |
| 8 | Branch prediction: history, target cache, return stack | Wrong predictions change timing only |
| 9 | Model 7, self-test, boundary scan, clock control | Data sheet values |
| 10 | Doom and Quake; synthesis | Frames as in QEMU |

Left for later steps:

- Step 6: the x87 cases of `design/i486_reference`, the last ones that `tb/test_protect.py` lists in LATER; the list has to be
  empty then. FERR# is constant in `k6_chip.sv` until x87 errors exist, and IGNNE# has no effect. SMM keeps the x87 registers as they are.
- Step 9: TCK, TMS, TDI and TRST# do nothing and TDO floats. The self-test at the end of RESET does not run.
- Always: in a group of operations from the ROM, no store may be placed before an access that can fault, and a
  store that hits code must let the whole instruction end first.
