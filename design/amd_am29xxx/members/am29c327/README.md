# AMD Am29C327 CMOS double-precision floating-point processor

**First documented: Advance Information datasheet, Publication `#09418`, Rev. `B`, Amendment `/0` (November 1987), in the 1988 *Am29C300/29300 Data Book* (pages `4-133..4-174`, block diagram `BD007610`).** Single-chip 64-bit CMOS floating-point and integer processor supporting IEEE 754 (including gradual underflow and trapped modes), DEC `F`/`D`/`G`, and IBM System/370 single/double precision formats, mixed-precision operations, an 8 × 65-bit internal register file (`RF7..RF0` with per-entry single/double precision tag), a three-input `(P * Q) + T` ALU (`57` instruction opcodes with input/output sign-change blocks), flow-through plus 1- and 2-stage pipelined MAC execution (`M20..M19`), 8 input bus demultiplexing modes (`M16..M14`), `FSEL` 32-bit output multiplexing, and `SLAVE`/`MSERR` comparator checking.

The RTL decomposes the wide combinational FP datapath into Yosys-0.71-compatible SystemVerilog submodules ([`amd_am29c327_dec.sv`](src/amd_am29c327_dec.sv), [`amd_am29c327_fmul.sv`](src/amd_am29c327_fmul.sv), [`amd_am29c327_fadd.sv`](src/amd_am29c327_fadd.sv), [`amd_am29c327_fenc.sv`](src/amd_am29c327_fenc.sv), and [`amd_am29c327_alu.sv`](src/amd_am29c327_alu.sv)) wrapped by the dual-edge I/O router, pipeline controller, and pad-split chip top ([`amd_am29c327.sv`](src/amd_am29c327.sv)).

- [Specification and assumptions](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Verification plan](plans/testplan.md)
- [References](references/README.md)
- [Verification results](report/final_report.md)

Run from the repository toolchain:

```sh
sh design/amd_am29xxx/members/am29c327/scripts/run_all.sh
```

## Roadmap ownership

Chip member: [ai_hw_engineer#178](https://github.com/hevangel/ai_hw_engineer/issues/178);
series card [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
