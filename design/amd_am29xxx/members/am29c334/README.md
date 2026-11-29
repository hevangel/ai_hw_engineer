# AMD Am29C334 CMOS four-port dual-access register file

**First documented: Preliminary datasheet, Publication `#08786`, Rev. `B`, Amendment `/0` (December 1987), in the 1988 *Am29C300/29300 Data Book* (pages `2-76..2-93`).** The low-power CMOS four-port dual-access 64 × 18-bit register file derived from the bipolar [Am29334](../am29334/README.md), adding a clocked pipelined mode (`PIPE = 0`) with internal per-byte data forwarding alongside full backward compatibility with the non-pipelined mode (`PIPE = 1`).

In Non-Pipelined Mode (`pipe_n_i = 1`), the device reproduces `Am29334` flow-through/latch operation with active-low byte-lane write enables (`WEAC/L/H`, `WEBC/L/H`), read/write address muxing, and level-sensitive output latches (`LEA`, `LEB`). In Pipelined Mode (`pipe_n_i = 0`), `WEAC`/`WEBC` become rising-edge clocks `CLKA`/`CLKB`, `YA`/`YB` become edge-triggered output registers ignoring `LEA`/`LEB`, and independent 9-bit byte-lane forwarding comparators (`A->A`, `B->A`, `B->B`, `A->B`) bypass live write data (`DA`, `DB`) around the dual-clock LVT RAM when a same-cycle read matches an active write address.

- [Specification and assumptions](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Verification plan](plans/testplan.md)
- [References](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29c334/scripts/run_all.sh
```

## Roadmap ownership

Chip member: [ai_hw_engineer#181](https://github.com/hevangel/ai_hw_engineer/issues/181);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
