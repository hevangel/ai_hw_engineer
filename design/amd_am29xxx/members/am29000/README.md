# Am29000 — Streamlined Instruction Processor (in progress)

Implementation of the AMD Am29000 three-bus 32-bit RISC processor
(Publication # 09075 Rev. C Amendment 0, November 1989, in the 1990
*29K Family Data Book*, pages 1-3..1-111), member of the Am29xxx series
([#158](https://github.com/hevangel/ai_hw_engineer/issues/158)).

## History and significance

The Am29000 is AMD's 29K RISC core: a full 32-bit three-bus
architecture (pipelined address, instruction and data buses), a
four-stage pipeline, 192 general-purpose registers with procedure
windowing, a 64-entry demand-paged MMU/TLB over a 4-gigabyte virtual
address space, a 512-byte Branch Target Cache, burst-mode channel
access, and a coprocessor port designed for the Am29027
floating-point accelerator (member am29027). Grades at 33/25/20/16
MHz; first documented in the 1987 *Am29000 User's Manual*
(`[introduction year to be pinned from the manual front matter]`).

It anchors the series: the 29027, 29050 and the 29K systems integrate
against this core's buses and cycle timing.

## Status

- Sources bound and extracted (`references/README.md`): datasheet
  chapter text + pin-page renders; the 1987 User's Manual and the
  surveyed nanochess Am29000 emulator (BSD-2-clause) as
  instruction-semantics and independent-oracle cross-references.
- `spec/spec.md` seeded with the sourced device contract; the pin
  inventory (141 signal pins) is derived; remaining sections carry
  `[derive]` markers pending the contract pull.
- RTL, oracle and verification are planned in
  `plans/implementation_plan.md` (oracle-first, am29027 flow).

See `spec/spec.md` for the derived contract and assumption ledger;
`plans/` for the staged plan.

## Layout

- `spec/spec.md` — derived specification (in progress).
- `references/` — datasheet provenance and extraction pointers.
- `plans/` — implementation/test plans.
- `src/`, `tb/`, `formal/`, `scripts/` — implementation (Phase 2+).
