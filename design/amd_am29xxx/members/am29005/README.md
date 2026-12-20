# AMD Am29005 — Low-Cost Streamlined Instruction Processor

**First documented: 1993\* (*Am29000 and Am29005 Streamlined Instruction Microprocessors Data Sheet*, Publication # `09075` Rev. E Amendment `/0`, February 1993; exact commercial introduction month unestablished).** Member of the Am29xxx series ([#228](https://github.com/hevangel/ai_hw_engineer/issues/228)).

## History and Significance

The Am29005 is the low-cost, 16 MHz (9 MIPS sustained) pin-compatible variant of the Am29000 in a 168-lead PQFP package. It retains the full 32-bit three-bus Harvard architecture, 192 general-purpose registers, burst/pipelined channels, timer, and Am29027 coprocessor interface, while omitting the 64-entry MMU/TLB and the 512-byte Branch Target Cache for price-sensitive embedded controllers.

## Implementation

- [`src/amd_am29005.sv`](src/amd_am29005.sv) — instantiates the parameterized shared core [`amd_am29000`](../am29000/src/amd_am29000.sv) with `HAS_MMU = 1'b0`, `HAS_BTC = 1'b0`, `CFG_PRL_VAL = 8'h00`.

## Verification

```sh
sh design/amd_am29xxx/members/am29005/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
