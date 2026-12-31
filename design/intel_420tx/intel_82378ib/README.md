# Intel 82378IB System I/O (SIO)

The PCI-to-ISA bridge of the Intel 420TX (Saturn) and 430LX chipsets. It joins
the ISA bus to PCI and carries the PCI arbiter, the AT-compatible DMA, timer
and interrupt controllers, the ISA address decoder and the utility bus decode.

- **First documented:** 1992. Intel unveiled the 82420 chip set around Comdex
  in November 1992 ([Microprocessor Report](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/061602.pdf), December 1992); the earliest Intel document located
  here is the March 1993 data book.
- **Why it matters:** it is part of Intel's first PCI chipset, and its data
  book refers to PCI Specification Revision 1.0.
- **Family:** [intel_420tx](../README.md). Issues
  [#624](https://github.com/hevangel/ai_hw_engineer/issues/624) and
  [#627](https://github.com/hevangel/ai_hw_engineer/issues/627).

## Status

[`intel_82378ib`](src/intel_82378ib.sv) is a PCI target and master and drives
an ISA bus:

- **PCI:** configuration, I/O, memory and interrupt acknowledge; positive or
  subtractive decode; retry while DMA or an ISA master owns ISA; a master for
  DMA memory; parity generation; the arbiter with retry masking, bus and
  resource lock and guaranteed access time.
- **ISA:** SYSCLK, 8 and 16-bit cycles with byte assembly, IOCHRDY, ZEROWS#,
  I/O recovery, refresh, ISA bus masters, three-way arbitration and the utility
  bus decode with its encoded chip selects.
- **DMA:** two 8237 controllers with page registers, the extended modes (32-bit
  addresses, type A, B and F timing with preemption, 16-bit devices counted by
  bytes, EOP input) and scatter/gather.
- **Buffers:** the 8-byte DMA/ISA master line buffer and the PCI master posted
  write buffer.
- **AT blocks:** two 8259 interrupt controllers and the 8254 timer (the
  repository's [8237](../../intel_8237/), [8259](../../intel_8259/) and
  [8253/8254](../../intel_8253_8254/) designs), ports 61h, 70h, 92h and F0h,
  the IRQ12/M and coprocessor error logic, NMI and the BIOS timer.

It runs in [saturn_486](../../../system/saturn_486/README.md), where a BIOS and
FreeDOS boot through it. That software does not use the DMA extensions, the
buffers' optional modes, lock, guaranteed access time or an ISA master; those are checked only by this
design's tests and proofs. Its registers have been
[compared with 86Box](oracle/expected_diffs.txt); bus cycles and DMA transfers
have not. Cycle lengths are whole SYSCLKs, not checked edge by edge against the
data book's waveforms. What is left out is listed in the
[specification](spec/spec.md).

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md),
  [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)
- [Bibliography](../references.md)

```sh
design/intel_420tx/intel_82378ib/scripts/run_all.sh
```
