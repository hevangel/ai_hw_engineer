# AMD-K6 implementation plan

The core is new RTL. It shares no core RTL with the K5: the scheduler, decoders,
caches, load and store path, x87 timing and microcode differ in structure.
Test programs, the PC board and the reference comparisons of the K5 are reused.
These were not derived from the K5's RTL.

**State:** steps 1 to 4 are done. Results are in the [report](../report/final_report.md).

| Step | Content | Done when |
| --- | --- | --- |
| 1 | Package, operation format, predecode, short, long and vector decoders | Every opcode of DS tables 10 to 12 decodes to the printed type and operations |
| 2 | Scheduler with renaming, units X and Y, branch unit | Proofs of issue, renaming and in-order retirement; OPT table 2 clock by clock |
| 3 | Sectored caches, TLBs, load and store units, store queue | Random programs with paging and self-modifying code match Unicorn |
| 4 | Bus unit and pins | Proof against DS figure 44; the K5's bus monitor adapted to DS ch. 6 |
| 5 | Vector ROM: protection, tasks, V86, SMM, debug | All inherited rules tested; protection cases of `design/i486_reference` |
| 6 | x87 | Random programs, masked and unmasked, match the host |
| 7 | MMX | Random programs match the host, also mixed with x87 |
| 8 | Branch prediction: history, target cache, return stack | Wrong predictions change timing only |
| 9 | Model 7, self-test, boundary scan, clock control | Data sheet values |
| 10 | Doom and Quake; synthesis | Frames as in QEMU |

Left for later steps:

- Step 5: the bus unit accepts I/O, special and interrupt acknowledge cycles and SCYC, and `k6_pins`
  remembers NMI, INIT, FLUSH# and SMI#; the microcode has to use them. So does the top `k6.sv`, with the pins that
  belong to it: FERR#, SMIACT#, ADSC#, VCC2DET, and the Tri-State Test mode's effect on all outputs.
- Step 5: segment limits and the wrap at 64 Kbytes are not checked. In a group of
  operations from the ROM, no store may be placed before an access that can fault, and a
  store that hits code must let the whole instruction end first.
