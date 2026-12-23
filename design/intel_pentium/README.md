# Intel Pentium family

[Family tracker #385](https://github.com/hevangel/ai_hw_engineer/issues/385)
covers the processor chips. The first implementation is the [P5](p5/), with dual
issue, split caches, branch prediction, x87 and the system features. It is not
cycle-accurate. System support remains open.

## Desktop member ledger

Examples anchor distinct hardware contracts. Frequencies are core/bus in MHz.
All have a 64-bit external data bus. The table samples production parts and
does not exhaust mobile, OverDrive, package or voltage variants.

| Member | Example and identification | Physical distinctions | Scope |
|---|---|---|---|
| [P5 #414](https://github.com/hevangel/ai_hw_engineer/issues/414) | SX948 D1 5/1/7, 60/60 | 273-pin ceramic PGA with heat spreader, 4.75–5.25 V. SX950 66/66 is rated 4.90–5.40 V. | [First target](p5/), split 8 KiB two-way caches and pipelined x87 |
| [P54C #415](https://github.com/hevangel/ai_hw_engineer/issues/415) | SX923 B3 5/2/2, 90/60 | 296-pin staggered PGA, B-step STD 3.135–3.465 V | [Research](p54c/), clock ratio, local APIC, dual processing and power management |
| [P55C MMX #416](https://github.com/hevangel/ai_hw_engineer/issues/416) | SL27J xB1 5/4/3, 200/66 | 296-pin plastic PGA, core 2.70–2.90 V and I/O 3.135–3.60 V | [Research](p55c/), larger caches, deeper pipeline and MMX |

## Why start with the P5 bus?

The original Pentium shipped in 1993. Its two in-order integer pipelines
share instruction supply. The U pipe accepts the general instruction stream,
while only eligible adjacent instructions can pair in V. Intel documents
PF, D1, D2, EX and WB stages, branch prediction, distinct code and data
caches, and a redesigned floating-point unit. A 486 execution core alone
cannot demonstrate these properties. The bus is independently observable
before the decoders exist. Its code reads exercise both single transfers
and a full line delivered in critical-quadword-first order.

## Intel primary sources

* [241595-002](https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241595-002.pdf),
  pp. 1–3, AC tables 3-3/4 and §4 cover 60/66 MHz architecture, clocks and package.
* [241428-003, Vol. 1](https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241428-003.pdf),
  Part I §§3.1–3.3, 4.3 and 6.3.2 cover U/V issue, reset and bus behavior.
* [243326-001](https://www.ardent-tool.com/CPU/docs/Intel/Pentium/spec_update/243326-001.pdf),
  p. 4 including notes 3–4 documents packages and 1993 shipments. The
  errata matrix and erratum 20 distinguish the D1 fix for the earlier FDIV
  defect. This motivates choosing D1 for the first implementation.
* [242480-041](https://www.ardent-tool.com/CPU/docs/Intel/Pentium/spec_update/242480-041.pdf),
  pp. 16 and 23 identify the later S-specs.
  [241997-010](https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241997-010.pdf)
  §§1.2, 2.1.1 and 4 describe P54C.
* [241428-005](https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241428-005.pdf),
  §§1.1–1.2 and appendix B cover MMX changes and B-step voltage limits.
  [243185-004](https://web.archive.org/web/20010613004625/http://www.intel.com/design/pentium/datashts/24318504.pdf),
  §1.2, tables 3 and 10 and §4 give MMX features, ratios, DC limits and packaging.
