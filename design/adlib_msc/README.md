# AdLib Music Synthesizer Card (1987)

The **AdLib Music Synthesizer Card** (Ad Lib Inc., 1987) is the original 8-bit ISA FM sound card for IBM PC, XT, and AT compatibles. Built around the **Yamaha YM3812 (OPL2)** synthesizer and **Yamaha YM3014B** floating-point DAC at I/O ports `388h`–`389h`, it established the first universal PC sound card standard before Sound Blaster adopted and extended its register interface.

## Why it matters

Before the AdLib card, IBM PC audio was limited to the single-bit PC speaker driven by the Intel 8253/8254 PIT. AdLib brought 9-voice FM synthesis to the ISA bus with a minimal, clean I/O port protocol (`388h` address/status, `389h` data) that was immediately supported by DOS games and became the backward-compatible FM foundation of the entire Sound Blaster family.

## First introduced

**1987.** Ad Lib Inc. (Quebec City, Canada) released the original AdLib Music Synthesizer Card in 1987 (widely documented as summer 1987; exact first-shipment day not claimed here).

Primary sources:
- Ad Lib Inc., *Ad Lib Music Synthesizer Card Programmer's Manual* (1987–1990)
- Yamaha Corporation, *YM3812 Application Manual* & *YM3014B Data Sheet*
- Related canonical issues: `hevangel/ai_engineer#137`, `hevangel/ai_hw_engineer#509`

## Status

Implemented and verified in SystemVerilog (`src/adlib_msc.sv`, instantiating [`yamaha_ym3812`](../yamaha_ym3812/README.md)):
- 8-bit ISA slot interface matching [`ibm_ega`](../ibm_ega/README.md) and [`ibm_vga`](../ibm_vga/README.md) (`reset_drv_i`, `a_i`, `d_i/d_o/d_oe_o`, `ior_n_i`, `iow_n_i`, `aen_i`, `osc_ce_i`)
- 10-bit ISA I/O decode for `388h`–`389h` gated by `!aen_i`, edge-qualified `IOW#` commit, and 14.31818 MHz `OSC` ÷ 4 divider (3.579545 MHz ΦM)
- Verified with Verilator lint, DOS AdLib detection and 2,200-sample polyphonic ISA playback against the independent YM3812 oracle, SymbiYosys formal (`bmc`/`prove`/`cover`), and Yosys synthesis

Run the full verification suite:

```sh
sh design/adlib_msc/scripts/run_all.sh
```

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)
