# AMD Am29200 — 32-Bit RISC Microcontroller

**First documented: 1992\* (*Am29200 and Am29205 RISC Microcontrollers Data Sheet*, Publication # `16361` Rev. C; exact launch month unestablished).** Member of the Am29xxx series ([#164](https://github.com/hevangel/ai_hw_engineer/issues/164)).

## History and Significance

The Am29200 is AMD's integrated 32-bit 29K RISC microcontroller for embedded laser printers and controllers, combining an Am29000-derived core (no MMU/BTC) with glueless 4-bank ROM and DRAM controllers, 6-port PIA, 2-channel DMA, 16-line PIO, Centronics parallel port, serial port, video serializer/deserializer, interrupt controller, timer, and IEEE 1149.1 JTAG.

## Verification

```sh
sh design/amd_am29xxx/members/am29200/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
