# AMD Am29202 — Low-Cost RISC Microcontroller with IEEE-1284 Parallel Interface

**First documented: 1995* (Pub. # `19716` Rev. A, March 1995; exact launch month unestablished).** Member of the Am29xxx series ([#229](https://github.com/hevangel/ai_hw_engineer/issues/229)).

## History and Significance

AMD Am29202 is a cost-reduced 29K RISC microcontroller featuring 32-bit instruction/data bus, IEEE Std 1284-1994 peripheral-side parallel port (Compatibility/Nibble/Byte/ECP modes), 12-line PIO, 2-port PIA, 4-bank ROM/DRAM controllers, 2-channel DMA, video serializer/deserializer, and IEEE 1149.1 JTAG (`IDCODE = 32'h0002_9202`). It shares the parameterized core [`amd_am29200`](../am29200/src/amd_am29200.sv) (`VARIANT = 2'd2`).

## Verification

```sh
sh design/amd_am29xxx/members/am29202/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Implementation plan](plans/implementation_plan.md) and [test plan](plans/testplan.md)
- [Verification results and final report](report/final_report.md)
