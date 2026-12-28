# Intel 82423TX (DPU, data path unit)

The data path chip of Intel's first PCI chip set, the
[420TX](../README.md): the 32-bit paths between the Intel486, main memory and
PCI, with posting buffers and byte parity. It works under the control of the
[82424TX](../intel_82424tx/). Issue
[#626](https://github.com/hevangel/ai_hw_engineer/issues/626).

Introduced with the chip set, unveiled in November 1992
([Microprocessor Report](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/061602.pdf),
December 1992). Splitting the data path out kept the 32-bit buses off the
controller, which then needed only addresses and control.

Intel's full data sheet was not located. The pins and features follow its
one-page summary; the control protocol is assumed. In
[`intel_420tx_host`](../src/intel_420tx_host.sv) it carries the processor's
data to and from PCI; the memory paths are not yet connected.

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Verification report](report/final_report.md)

Run `sh scripts/run_all.sh` (Verilator, SymbiYosys, Yosys).
