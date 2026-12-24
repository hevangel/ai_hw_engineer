# TI SN76489AN programmable sound generator

**First introduced: 1979** according to the
[SN76489 historical summary](https://en.wikipedia.org/wiki/Texas_Instruments_SN76489).
Some secondary sources say 1980, and no TI announcement was located, so the
year is approximate.

Three square-wave tone channels, one noise channel and a 2 dB attenuator per
channel, written through a single 8-bit port. It provided the sound of the
TI-99/4A, BBC Micro, ColecoVision and Sega SG-1000, and Sega built a variant
into its later consoles.

**Status:** functional model of the discrete TI part. Analog output, the
exact READY timing and power-up register contents are not modelled.

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [References](references/README.md)
- [Verification report](report/final_report.md)

```sh
sh design/ti_sn76489/scripts/run_all.sh
```
