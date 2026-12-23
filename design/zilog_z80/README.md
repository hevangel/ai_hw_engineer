# Zilog Z80: eight-bit microprocessor

**First introduced: July 1976.** The launch date is stated by the
[Z80 historical summary](https://en.wikipedia.org/wiki/Zilog_Z80) (infobox
"Launched July 1976", narrative "the Z80 was officially launched in July
1976"), which also records the first working samples returning from Mostek on
9 March 1976. Only the month is claimed: no primary Zilog announcement of a
specific day was located, so day-level precision is not asserted.

The Z80 was designed by Federico Faggin and Masatoshi Shima after they left
Intel, and it is the reason the 8080's software base outlived the 8080. It
executes the 8080 instruction set as a binary-compatible subset while adding a
complete alternate register file, IX/IY index registers, bit operations, block
copy/search/IO instructions, three interrupt modes with a vector table, and
built-in DRAM refresh in a single 5 V, single-clock 40-pin package. That
combination — cheaper boards, faster interrupt response, 8080 compatibility —
put it in the TRS-80 Model I, the Osborne 1, the ZX Spectrum, CP/M machines
generally and a long tail of embedded designs
([Z80 historical summary](https://en.wikipedia.org/wiki/Zilog_Z80)). It stayed
in production until June 2024.

This design reconstructs the NMOS part (Z8400 family: 2.5/4/6/8 MHz grades),
including the undocumented behavior that compatibility suites actually check:
SLL, IXH/IXL/IYH/IYL, the DD-CB register-copy forms, `ED 70`/`ED 71`, ED
duplicate encodings, prefix-ignore rules and the F3/F5 flag sources fed by the
Q latch and WZ/MEMPTR. There are two engines: a functional transaction-bus core verified by an independent oracle
and the ZEXALL/ZEXDOC exercisers, and a native M-cycle engine that
drives the pins. The native engine is what the dependent TRS-80 Model I system
will use.

## Status

The functional core implements the whole NMOS instruction set, documented and
undocumented, with MEMPTR and the Q latch, NMI, the three interrupt modes and
HALT. The native engine puts it on Z80 pins with refresh, `WAIT` and `BUSRQ`.

| Check | Result |
|---|---|
| [SingleStepTests/z80](https://github.com/SingleStepTests/z80), 1,604 encodings, 1,000 cases each: state, MEMPTR, Q latch, memory and every bus transfer | no difference |
| ZEXDOC and ZEXALL | 67 of 67 groups pass in each |
| Pinned superzazu/z80 emulator | no difference, except flags that it does not model |
| Interrupts and HALT with 0, 1 and 3 stalled clocks per transfer | pass |
| Native engine pin traces | pass |
| Formal bmc, cover, prove | pass |
| Yosys | 30,820 generic cells; 4,498 LUT4 and 371 flip-flops for iCE40 |

Open: the native engine does not add the internal T-states of instructions such
as `INC (HL)`, `JR` and `PUSH`, and it spends two extra clocks between bus
cycles, so its instruction timing is not that of the chip. The TRS-80 Model I
system needs that. The [report](report/final_report.md) has the details.

**Board timing wrapper.** The functional core has a clock enable (`ce_i`), and
`src/zilog_z80_timed.sv` wraps it to spend the documented T-state total of each
instruction, for boards such as the [SG-1000](../../system/sega_sg_1000/).
`sh design/zilog_z80/scripts/run_timing.sh` compares 10,638 instruction cases with
superzazu/z80 and checks NMI and IM 0/1/2 entry after four kinds of
instruction: 0 mismatches. Internal states are placed after the instruction, and this is
not the native bus-cycle engine.

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Sources, oracle and software provenance](references/README.md)
- [Verification report](report/final_report.md)

Run the regression in the project's hardware-tool environment. The software
images and the corpus are downloads; [references](references/README.md) says
where they come from. Without `Z80_CORPUS` and `Z80_ZEX` the script skips those
two and says so.

```sh
Z80_CORPUS=/path/to/z80/v1 Z80_ZEX=1 sh design/zilog_z80/scripts/run_all.sh
```

Historical dating and technical boundaries follow the
[design index](../README.md) conventions; the index records the July 1976
launch and the provenance note for this entry.
