# AMD Am29C325 CMOS 32-bit floating-point processor

**First documented: Advance Information datasheet in the 1988 *Am29C300/29300 Data Book* (PDF pages 4-78..4-132).** The low-power CMOS derivative of the bipolar Am29325 32-bit floating-point processor (< 1/4 the power of the Am29325, in a 145-lead PGA without heatsink), paired with the CMOS Am29C332 ALU and Am29C323 multiplier.

The datasheet explicitly specifies that the Am29C325 is **"Pin and functionally compatible with the Bipolar Am29325"** (`db1988`, p. 4-78), exposing the same 24 signal groups (`CLK`, `ENR`, `ENS`, `ENF`, `FT0`, `FT1`, `I0-2`, `I3`, `I4`, `IEEE/DEC`, `RND0-1`, `PROJ/AFF`, `S16/32`, `ONEBUS`, `OE`, `R0-31`, `S0-31`, `F0-31`, and 6 status flags) and performing single-cycle IEEE 754 / DEC F_floating arithmetic, conversions, and 32-/16-bit single/two-bus I/O modes.

Per the series rules, this member shares the [Am29325 RTL and verification suite](../am29325/README.md); no RTL is duplicated. Its qualification evidence is the full `Am29325` verification run executed through this member's wrapper (`scripts/run_all.sh`), with CMOS electrical characteristics and speed grades (`-1`/`-2` ordering bins) outside the digital contract.

- [Specification and assumptions](spec/spec.md)
- [References](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29c325/scripts/run_all.sh
```

## Roadmap ownership

Chip member: [ai_hw_engineer#177](https://github.com/hevangel/ai_hw_engineer/issues/177);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
