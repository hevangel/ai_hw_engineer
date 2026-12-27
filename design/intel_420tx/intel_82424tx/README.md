# Intel 82424TX Cache and DRAM Controller (CDC)

The host bridge of the Intel 420TX (Saturn) chipset: it joins the Intel486 bus
to PCI and controls main memory and the second-level cache, with the 82423TX
data path unit.

- **First documented:** 1992. Intel unveiled the 82420 chip set around Comdex
  in November 1992 ([Microprocessor Report](https://www.cecs.uci.edu/~papers/mpr/MPR/ARTICLES/061602.pdf), December 1992).
- **Why it matters:** it is the processor side of Intel's first PCI chipset.
- **Family:** [intel_420tx](../README.md). Issues
  [#624](https://github.com/hevangel/ai_hw_engineer/issues/624) and
  [#625](https://github.com/hevangel/ai_hw_engineer/issues/625).

## Status

Seventh milestone, **built without this chip's data sheet**. Intel's order
290467 has not been found; only its two-page summary has. The register map
comes from a sibling chip's data sheet, FreeBSD and 86Box, each tagged in the
[specification](spec/spec.md). Treat it as a reconstruction. The DRAM timing is
this design's own.

[`intel_82424tx`](src/intel_82424tx.sv) is an Intel486 bus slave, a fast page
mode DRAM controller, a second level cache controller, a PCI master and a PCI
target, with posted writes and bursts in all three directions, PCI configuration mechanism #2,
Turbo-Reset Control, the configuration registers and the memory decoder (DRAM
rows, attribute map, SMRAM, cacheability). In simulation it reads and writes
DRAM, programs the repository's [82378IB](../intel_82378ib/README.md), and ISA
DMA through that chip reaches memory with both caches kept coherent. The second
level cache works with SRAM models in write-through and write-back mode; its
timing is this design's own. A PC BIOS runs its self test on it in
[saturn_486](../../../system/saturn_486/README.md) with the reset settings, and
firmware written here configures it there.

## Documents

- [Specification and assumptions](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md) and [formal plan](plans/formal_plan.md)
- [Report](report/final_report.md)
