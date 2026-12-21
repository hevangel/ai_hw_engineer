# Yamaha YM3812 (OPL2)

The **Yamaha YM3812** (FM Operator Type-L II, **OPL2**) is a 2-operator, 9-channel FM sound synthesizer IC introduced by Yamaha in 1985. It became the foundational FM audio chip of the IBM PC era, powering both the **AdLib Music Synthesizer Card (1987)** and **Creative Sound Blaster 1.0 / 1.5 / 2.0 (1989–1991)** alongside its companion **YM3014B** floating-point serial DAC.

## Why it matters

The YM3812 defined the PC FM music standard: its 9-channel 2-operator FM architecture, 4 selectable waveforms, 5-voice rhythm percussion mode, dual hardware timers (`80 µs` and `320 µs`), and register map (`0x01`–`0xF5`) became the baseline audio target for hundreds of DOS games and music trackers, and remained backward-compatible in Yamaha's YMF262 (OPL3).

## First introduced

**1985.** Yamaha's YM3812 Application Manual and historical product literature date the YM3812 (OPL2) introduction to 1985; the exact commercial launch month is not established here.

Primary sources:
- Yamaha Corporation, *YM3812 FM Operator Type-L II (OPL2) Application Manual* (1985 / 1987)
- Yamaha Corporation, *YM3014B D/A Converter Data Sheet*
- Canonical issue: `hevangel/ai_hw_engineer#509` (transferred from `hevangel/ai_engineer#124`)

## Status

Implemented and verified in SystemVerilog (`src/ym3812_tables_pkg.sv`, `src/ym3812_dac_enc.sv`, `src/yamaha_ym3812.sv`):
- Full 18-operator / 9-channel FM + additive synthesis with exact 256-entry Log-Sine and Exponential ROMs
- All 4 waveforms (`WS 0..3` gated by `0x01[5]`), feedback (`FB 0..7`), ADSR + KSR + KSL + TL + EGT, AM/VIB LFOs, CSM, and 5-voice rhythm percussion (`BD, SD, TOM, TC, HH`) with 23-bit LFSR noise
- Dual hardware timers (Timer 1: 288 ΦM / 80 µs; Timer 2: 1152 ΦM / 320 µs) with independent masks and `IRQ_RST`
- 16-bit signed linear PCM output at `ΦM / 72` (~49,716 Hz) plus YM3014B floating-point mantissa/exponent and serial pins (`MO`, `SH`, `SY`)

Run the full verification suite:

```sh
sh design/yamaha_ym3812/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)
