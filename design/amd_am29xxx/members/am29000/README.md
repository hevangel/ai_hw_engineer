# AMD Am29000 — Streamlined Instruction Processor

**First documented: 1987\* (*Am29000 User's Manual*, © 1987 Advanced Micro
Devices); primary datasheet contract: Publication # 09075 Rev. C Amendment 0,
November 1989 (*1990 AMD 29K Family Data Book*, pp. 1-3..1-111).** Member of
the Am29xxx series ([#158](https://github.com/hevangel/ai_hw_engineer/issues/158)).

## History and significance

The Am29000 is AMD's 29K RISC core: a full 32-bit three-bus architecture
(pipelined address, instruction, and data buses), a four-stage pipeline, 192
general-purpose registers with procedure-window stack banking, a 64-entry
2-way set-associative demand-paged MMU/TLB over a 4-gigabyte virtual address
space, a 512-byte Branch Target Cache (BTC), burst-mode instruction and data
channel access, and a coprocessor port designed for the Am29027
floating-point accelerator (`members/am29027`). Speed grades spanned 33, 25,
20, and 16 MHz. The date `1987*` reflects the copyright of the *Am29000 User's
Manual* rather than an exact commercial launch month; detailed timing and
revision C opcodes follow the November 1989 Rev. C datasheet.

It anchors the 29K series: the Am29027 accelerator and 29K systems integrate
against this core's three-bus channel protocol and pipeline timing.

## Architecture and Implementation

- `src/amd_am29000_pkg.sv` — shared SPR, CPS, CFG, STAT, and trap vector constants.
- `src/amd_am29000_alu.sv` — 32-bit integer ALU, 64-to-32 funnel/extract/insert byte and half-word datapath, `MUL`/`MULL`/`MULU`/`DIV0`/`DIV`/`DIVL`/`DIVREM` step units, compares, and asserts.
- `src/amd_am29000_mmu.sv` — 64-entry 2-way set-associative TLB supporting 1/2/4/8 KB pages, `MFTLB`/`MTTLB`, LRU replacement, and Supervisor/User R/W/X + `LOADSET` RW checking.
- `src/amd_am29000_btc.sv` — 512-byte (32 × 4-word, 2-way) Branch Target Cache with `CFG.CD` inhibit, `INV`/`IRETINV` invalidation, and 4-beat fill.
- `src/amd_am29000.sv` — top-level 141-pin-equivalent synchronous core: 4-entry IPB, 192×32 register file (`SP`, `gr64..gr127`, `lr0..lr127`), primary + pipelined + burst instruction and data channels, `BREQ_n`/`BGRT_n`/`BINV_n`/`LOCK_n`, programmable timer (`TMC`/`TMR`), interrupts/traps (`INTR_n[3:0]`, `TRAP_n[1:0]`, `WARN_n`, `CFG.VF`), Master/Slave `MSERR_n`, and `CNTL[1:0]` debug/test modes.

## Verification and Reproduction

Run the complete verification gate (Verilator lint, oracle self-check,
4-stage C++/Verilator differential & hardware simulation, SymbiYosys formal
`bmc`/`prove`/`cover`, and Yosys generic synthesis) from the repository root
inside the `ai-hw-engineer` container:

```sh
sh design/amd_am29xxx/members/am29000/scripts/run_all.sh
```

Highlights verified with zero mismatches (`report/final_report.md`):
- **Oracle & Independent Reference**: `--check-table` passes; Stage 1 replays seeded architectural instruction streams in simple, pipelined+burst, and waitstate (`i_wait=2, d_wait=1`) bus modes (`3 × 257 + 2 × 257` steps).
- **Hardware Protocols & MMU/Async**: Stage 2 verifies `CNTL` halt/load-test, `TEST_n`/`MSERR_n`, 1 KB burst split, `LOADM`/`STOREM` register wrap (`127->128`, `255->128`), `CDA_n` coprocessor writes, `LOADSET`/`LOCK_n`, `BREQ_n`/`BGRT_n`, `BTC` hit/invalidate, and `DERR_n`; Stage 3 verifies 4 KB TLB translation, `IO` space, `LOADSET` RW protection trap with `CFG.VF=1`, timer, `WAIT` mode, `INTR_n` priority, and `WARN_n` falling-edge trap.
- **Real Software & 1997 G11 Boot ROM**: Stage 4 verifies compiled Am29000 arithmetic/Fibonacci kernels (`216` steps) and `453` steps of authentic 1997 G11 boot ROM code cross-checked against `nanochess/Am29000` (`449` checked instructions plus documented pre-boot/divergent opcodes).
- **Formal & Synthesis**: SymbiYosys (`smtbmc yices`) passes `bmc` (depth 10), `prove` (k-induction depth 2), and `cover` (depth 13, all 7 targets reached); Yosys 0.71 (`-noabc`) synthesizes cleanly (`510,978` hierarchical cells, `16,340` flip-flops, `0` check errors).

## Documents

- [Specification and assumption ledger](spec/spec.md)
- [Manufacturer provenance and extracted sources](references/README.md)
- [Implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md), and [formal plan](plans/formal_plan.md)
- [Verification results and final report](report/final_report.md)

