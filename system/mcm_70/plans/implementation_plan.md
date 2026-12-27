# MCM/70 implementation plan

Issue: [hevangel/ai_hw_engineer#447](https://github.com/hevangel/ai_hw_engineer/issues/447).
Read [spec/spec.md](../spec/spec.md) first.

## Approach

Reuse the repository 8008 path exactly as the SCELBI 8B does
(`intel_8008_native` inside `board/intel_8008_bus.sv`), and put the MCM/70's
own boards behind it in `src/mcm_70.sv`. No CPU change: a defect in the 8008
is filed as a separate issue with a regression.

## Milestones

| # | Milestone | Output | Status |
| --- | --- | --- | --- |
| M1 | Specification | `spec/spec.md` with sources, assumption ledger, memory and I/O maps | done |
| M2 | Memory and ROM banking | `src/mcm70_memory.sv`: 6 KiB fixed ROM, 2 KiB banked window, 8 KiB RAM, bank register from `OUT 8` | planned |
| M3 | I/O and peripherals | `src/mcm70_io.sv`: keyboard matrix, Self-Scan display memory output, cassette cell model, printer/device selection, power/reset | planned |
| M4 | Whole-system integration | `src/mcm_70.sv` wrapping CPU bus + memory + I/O, debug outputs (PC, A, flags, bank, device, tape status) | planned |
| M5 | Firmware boot | `tb/tb_boot.sv`: START, `MCM/APL`, RETURN, `2+2` -> `4` with the authentic ROMs | planned |
| M6 | APL acceptance | `tb/tb_apl.sv`: arithmetic, `iota`, reduce, scan, reshape, indexing, matrices, user-defined functions, workspace commands | planned |
| M7 | Cassette | `tb/tb_tape.sv`: `[]XN`, `[]XR`, `[]XW`, `[]WC` against `utils.tp` / `empty.tp` | planned |
| M8 | Lint and synthesis | `scripts/run_lint.sh`, `scripts/run_synth.sh` | planned |
| M9 | Browser frontend (functional) | `host/`: C++ Verilator runner + HTTP server; `host/web/`: enclosure, APL keyboard, plasma display, cassette controls, START/OFF, dev view | planned |
| M10 | Frontend polish | Separate stage, blocked by M9, per `spec/project_manager.md` | planned |

## Design notes

- Keep the CPU clock domain simple: one `clk`, CPU enabled by a `cpu_enable`
  from the power/START state.
- The keyboard matrix lives in RTL; the host only supplies a character
  queue, so JS never interprets APL.
- Cassette media are host files; the RTL sees a byte stream plus the status
  bits (the SCELBI paper-tape-reader FIFO pattern fits).
- Media (ROM/tape images) are never committed: `scripts/fetch_media.sh`
  stages them under the git-ignored `media/`.
- All browser wording/labels go in a JSON file, following the repository rule
  that user-visible text is data.
