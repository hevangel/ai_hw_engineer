# AMD Am29C332 CMOS 32-bit arithmetic logic unit

**First documented: Advance Information datasheet (Publication #09288, Rev. C, Amendment /0, January 1988) in the 1988 *Am29C300/29300 Data Book* (pages 2-37..2-93).** The low-power CMOS counterpart to the bipolar Am29332 32-bit non-cascadable ALU, targeting 110 ns standard / 80 ns speed-selected microcycle times in a 169-lead PGA.

Verification against the 1988 Data Book (`2-37..2-93`) confirms that the Am29C332 exposes the identical external pin interface (`2-44`), 64-in/32-out funnel shifter, 32-bit priority encoder, mask generator, byte even parity, master/slave diagnostic mode, modified-Booth multiply / nonrestoring divide hardware, 32-bit status and `Q` registers, and FORMAT 1 / FORMAT 2 instruction set (`2-50..2-51`) as the bipolar Am29332 (`Speed Select` `-1`/`-2` is an AC ordering bin only, `2-42`).

Per the series rules, this member shares the [Am29332 RTL and verification suite](../am29332/README.md); no RTL is duplicated. Its qualification evidence is the full `Am29332` verification run executed through this member's wrapper (`scripts/run_all.sh`), with CMOS electrical characteristics and speed bins outside the digital contract.

- [Specification and assumptions](spec/spec.md)
- [References](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29c332/scripts/run_all.sh
```

## Roadmap ownership

Chip member: [ai_hw_engineer#180](https://github.com/hevangel/ai_hw_engineer/issues/180);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
