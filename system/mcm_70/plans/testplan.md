# MCM/70 test plan

Issue: [hevangel/ai_hw_engineer#447](https://github.com/hevangel/ai_hw_engineer/issues/447).

Media-dependent tests skip with an explicit message when `media/` has not
been staged by `scripts/fetch_media.sh`.

## Levels

| Level | Test | What it checks |
| --- | --- | --- |
| Unit | `tb/tb_memory.sv` | Address decode: fixed ROM, banked window (`OUT 8` selects bank A[7:4]), RAM, display-memory region aliasing inside RAM |
| Unit | `tb/tb_keyboard.sv` | Column mask to row bits for a representative key set; no key reads 0 |
| Unit | `tb/tb_display.sv` | Self-Scan column bytes appear from `2021`-`20FE`, inverted; writes to display memory are visible |
| Unit | `tb/tb_tape.sv` | Cassette status bits and byte stream for the documented `OUT 10`/`OUT 11`/`INP 2`/`INP 3` sequences |
| Firmware | `tb/tb_boot.sv` | START, `MCM/APL`, RETURN, `2+2` -> `4` |
| Firmware | `tb/tb_apl.sv` | APL acceptance expressions (see spec) |
| Firmware | `tb/tb_tape_fw.sv` | `[]XN`, `[]XR`, `[]XW`, `[]WC` with `utils.tp` |
| Long run | interactive session | A long session without a crash or lost state |
| Lint | `scripts/run_lint.sh` | `verilator --lint-only -Wall` |
| Synthesis | `scripts/run_synth.sh` | Yosys elaborates the whole system |
| Formal | `formal/` | Where a property is meaningful (bank register, display window decode) |
| Backend | `scripts/test_backend.py` | HTTP API drives the Verilator runner: state, keyboard, START/OFF, tape mount |

## Oracles and independence

- The authentic MCM/APL firmware is the primary oracle: if the RTL boots it
  and evaluates APL, the CPU integration and memory map are right.
- The MCM70E-derived model (read-only cross-check) is an independent
  second opinion for keyboard codes and tape status; disagreements are
  recorded rather than silently resolved.
- A modern APL (GNU APL or Dyalog) is used only to sanity-check expected
  results of the APL expressions, never as a substitute for the MCM/APL run.

## Pass criteria

Each test prints `PASS`/`FAIL` with the observed and expected values and
exits nonzero on failure. `scripts/run_all.sh` runs every available level in
order and stops on the first failure.
