# AMD Am29205 — Low-Cost 16-Bit Bus RISC Microcontroller

**First documented: 1992* (Pub. # `16361` Rev. C; exact launch month unestablished).** Member of the Am29xxx series ([#165](https://github.com/hevangel/ai_hw_engineer/issues/165)).

## History and Significance

AMD Am29205 is a cost-reduced 29K RISC microcontroller featuring 16-bit external instruction/data bus, 8-line PIO, 2-port PIA, 2-bank ROM/DRAM controllers, 2-channel DMA, Centronics parallel, serial, video serializer, and IEEE 1149.1 JTAG (`IDCODE = 32'h0002_9205`). It shares the parameterized core [`amd_am29200`](../am29200/src/amd_am29200.sv) (`VARIANT = 2'd1`).

## Verification

```sh
sh design/amd_am29xxx/members/am29205/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
