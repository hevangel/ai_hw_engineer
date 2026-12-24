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

First milestone. [`intel_82378ib_core`](src/intel_82378ib_core.sv) has the
configuration registers, MEMCS# / ISA-to-PCI / BIOS decode, utility bus and
relocatable I/O decode, the PCI arbiter and the BIOS timer. It has **no PCI or
ISA bus interface and no DMA, timer or interrupt controller yet**, so it
cannot run software.

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md),
  [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)
- [Bibliography](../references.md)

```sh
design/intel_420tx/intel_82378ib/scripts/run_all.sh
```
