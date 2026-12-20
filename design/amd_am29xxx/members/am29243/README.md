# AMD Am29243 — Enhanced RISC Data Microcontroller (No Video Interface)

**First documented: 1994\* (cited in 1995 *Evaluating and Programming the 29K RISC Family*; EH datasheet Publication # `20068` Rev. A, May 1997; exact launch month unestablished).** Member of the Am29xxx series ([#167](https://github.com/hevangel/ai_hw_engineer/issues/167)).

## History and Significance

AMD Am29243 is a cached 29K RISC microcontroller featuring 4-KB I-cache, 2-KB D-cache, single-cycle 32×32 hardware multiplier, MMU/TLB, 4-channel DMA, 16-line PIO, parallel/serial, NO video interface, JTAG (`IDCODE = 32'h0002_9243`).

## Verification

```sh
sh design/amd_am29xxx/members/am29243/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
