# AMD Am29245 — Low-Cost Cached RISC Microcontroller

**First documented: 1994\* (cited in 1995 *Evaluating and Programming the 29K RISC Family*; EH datasheet Publication # `20068` Rev. A, May 1997; exact launch month unestablished).** Member of the Am29xxx series ([#168](https://github.com/hevangel/ai_hw_engineer/issues/168)).

## History and Significance

AMD Am29245 is a cached 29K RISC microcontroller featuring 4-KB I-cache, MMU/TLB, 2-channel DMA, 16-line PIO, parallel/serial, video serializer/deserializer, NO data cache and NO hardware multiplier, JTAG (`IDCODE = 32'h0002_9245`).

## Verification

```sh
sh design/amd_am29xxx/members/am29245/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
