# AMD Am29516 16 x 16-bit parallel multiplier

**First documented: 1986 (ADVANCED INFORMATION chapter, 1986 Am29500
Family Handbook, page 132; final CMOS-family datasheet Publication #
09130 Rev B, February 1988).** The bipolar member of the Am29500
signal-processing family: a high-speed 16 × 16-bit parallel multiplier
generating a 32-bit product, pin and functionally compatible with the
TRW MPY-16HJ. Two 17-bit input registers hold the X and Y operands
with their registered mode controls (XM/YM: two's complement or
unsigned; mixed operands give a two's-complement product). The FA
format-adjust control selects the full 32-bit product or the
left-shifted 31-bit two's-complement form (sign replicated in the LSP
MSB) that represents the (−1)×(−1) overflow correctly; the registered
RND control rounds the MSP by adding one to the LSP MSB after format
adjust. Two 16-bit output registers (MSP, LSP) hold the product —
transparent under FT — and a multiplexer (MSPSEL LOW = MPY16HJ
behavior) routes either half to the three-state product port while
the LSP is separately routed to the bidirectional Y port under OEL.
The Am29516 clocks each register independently (CLKX, CLKY, CLKM,
CLK L); the single-clock Am29517 with ENX/ENY/ENP enables is the
sibling member. A/–1 suffixes are speed grades; L suffixes are
low-power.

The reconstruction uses the CMOS-family datasheet (Am29C516A/29C517A,
Publication # 09130 Rev B) as the functional contract of record — the
bipolar part's own datasheet is not in the bound sources, and the
family treats 29C derivatives as sharing the bipolar contract — with
the 1986 handbook chapter as bipolar provenance.

- [Specification and assumptions](spec/spec.md)
- [Manufacturer provenance](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29516/scripts/run_all.sh
```

The suite runs the transcription guard (multiply modes, FA/RND, ports,
commit rules, and the RND OR-gate subtlety), lint, formal
bmc/k-induction/cover (structural-shadow commit contract), 4,085
lockstep clock-state vectors independently verified against exact
integer arithmetic, then synthesis (4,595 cells / 67 flops with
`-noabc`; the documented die is ~7,300 gates).

## Roadmap ownership

Chip member: [ai_hw_engineer#233](https://github.com/hevangel/ai_hw_engineer/issues/233);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
