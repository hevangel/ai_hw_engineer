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

Second milestone. [`intel_82378ib`](src/intel_82378ib.sv) is a PCI target:
type 0 configuration, I/O and memory cycles with positive or subtractive
decode, and interrupt acknowledge. Behind it are two 8237 DMA controllers
with page registers, two 8259 interrupt controllers and the 8254 timer (the
repository's [8237](../../intel_8237/), [8259](../../intel_8259/) and
[8253/8254](../../intel_8253_8254/) designs), ports 61h, 70h, 92h and F0h,
the IRQ12/M and coprocessor error logic, NMI, the BIOS timer, the decoders
and the PCI arbiter.

It does **not yet run software in a system**: there is no ISA bus timing, no
PCI master (so DMA moves no data by itself), no ISA master, no buffers and no
scatter/gather DMA, and no BIOS has been executed against it.

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md),
  [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)
- [Bibliography](../references.md)

```sh
design/intel_420tx/intel_82378ib/scripts/run_all.sh
```
