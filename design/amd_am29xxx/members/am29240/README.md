# AMD Am29240 — Enhanced High-Performance RISC Microcontroller

**First documented: 1994\* (cited in 1995 *Evaluating and Programming the 29K RISC Family*; EH datasheet Publication # `20068` Rev. A, May 1997; exact launch month unestablished).** Member of the Am29xxx series ([#166](https://github.com/hevangel/ai_hw_engineer/issues/166)).

## History and Significance

AMD Am29240 is a cached 29K RISC microcontroller featuring 4-KB I-cache, 2-KB D-cache, single-cycle 32×32 hardware multiplier, MMU/TLB, 4-channel DMA, 16-line PIO, 4-bank ROM/DRAM, 6-port PIA, parallel/serial, video serializer/deserializer, JTAG (`IDCODE = 32'h0002_9240`).

## Verification

```sh
sh design/amd_am29xxx/members/am29240/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
