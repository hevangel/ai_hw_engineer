# AMD Am29510 16 x 16-bit multiplier/accumulator

**First documented: 1986 (PRELIMINARY chapter, 1986 Am29500 Family
Handbook, page 131, Order # 03563C).** The 16-bit member of the
Am29500 signal-processing family: a high-speed 16 × 16
multiplier/accumulator. The X and Y input registers accept 16-bit
two's-complement or unsigned operands (registered TC control); a third
register stores TC, RND (round the MSP by adding a 2^15-weight bit to
the product), ACC (accumulate), and SUB/ADD — clocked whenever either
input register is clocked. The 32-bit product is zero-filled or
sign-extended to the 35-bit accumulator/output register (3-bit extended
product XTP + 16-bit MSP + 16-bit LSP), whose functions are LOAD, ADD,
SUBTRACT, and PRELOAD from the bidirectional 35-bit P port. The three
output-port sections have dual-function pins: active-LOW output
enables in normal operation and active-HIGH per-section preload
enables during PREL. Each of the input registers and the output
register has an independent clock (CLKx, CLKy, CLKp). The Am29L510 is
the low-power version. In the Am29500 reference architectures the part
performs the multiply-accumulate work alongside the Am29516 multiplier
and Am29501A pipeline processor.

The reconstruction uses the Am29510 one-page PRELIMINARY chapter as the
bipolar provenance plus the LMA1010/2010 datasheet (Logic Devices) —
listed by its manufacturer as replacing the AMD Am29510 — as the
functional contract of record for the detailed tables.

- [Specification and assumptions](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29510/scripts/run_all.sh
```

The suite runs the transcription guard (multiply modes, rounding, all
four accumulator functions, the preload gating, and the control-
register OR-gate subtlety), lint, formal bmc/k-induction/cover
(structural-shadow commit contract), 4,132 lockstep clock-state
vectors independently verified against exact integer arithmetic, then
synthesis (3,411 cells / 36 flops with `-noabc`).

## Roadmap ownership

Chip member: [ai_hw_engineer#183](https://github.com/hevangel/ai_hw_engineer/issues/183);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
