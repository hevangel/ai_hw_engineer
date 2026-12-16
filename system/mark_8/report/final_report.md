# Mark-8 final report

Issue: [hevangel/ai_hw_engineer#449](https://github.com/hevangel/ai_hw_engineer/issues/449)
Date: 2026-12-16
Branch: `system/mark_8` (worktree `worktree/mark-8`)

## Summary

The Mark-8 is reconstructed as a SystemVerilog system around the repository's
existing Intel 8008 CPU. The design covers the front panel's address latches
and manual controls, four 1 KiB memory boards, two input ports, seven output
latches, the switch-register interrupt instruction port, run/step control and
the 32-LED readout. A browser front panel drives the RTL through a Verilator
host process and contains no CPU or peripheral logic itself. Strict lint,
the panel regression, synthesis, the panel build and the HTTP backend test all
pass.

The 8008 sources were used unmodified (`git diff -- design/intel_mcs8` is
empty). No CPU defect was found in the instruction paths exercised here, so
there is nothing to report against the 8008 design.

## Commands and results

Run inside the project tool image with the worktree mounted at `/work`:

```sh
docker run --rm -v "<checkout>:/work" -w /work ai-hw-engineer:latest \
    sh system/mark_8/scripts/run_all.sh
```

`run_all.sh` runs the following and ends with `Mark-8 complete flow passed`:

| Step | Command | Result |
| --- | --- | --- |
| Strict lint | `sh system/mark_8/scripts/run_lint.sh` | `Mark-8 strict lint passed` |
| Panel RTL regression | `sh system/mark_8/scripts/run_sim.sh` | `MARK-8 PANEL TESTS PASSED` |
| Synthesis | `sh system/mark_8/scripts/run_synth.sh` | `Mark-8 synthesis passed` |
| Panel host build | `sh system/mark_8/scripts/build_panel.sh` | simulator built at `build/obj_panel/Vmark8` |
| HTTP backend test | `python3 system/mark_8/scripts/test_backend.py` | `MARK-8 BACKEND TESTS PASSED` |

The host panel itself is launched with:

```sh
docker run --rm -p 127.0.0.1:8080:8080 -v "<checkout>:/work" -w /work \
    ai-hw-engineer:latest sh system/mark_8/scripts/run_system.sh
```

and opened at `http://127.0.0.1:8080/`.

## What the tests prove

- Manual LAH/LAL address entry, DEPOSIT/EXAMINE with 14-bit auto-increment,
  and the JAM + STEP interlock.
- Memory decode across all four boards, including the top word `0FFF` and
  unmapped `1000`.
- `INP 0` -> `OUT 8` -> HLT on the real 8008, with the output latch shown on
  the panel LEDs.
- Interrupt restart of a halted program from the switch-register instruction
  byte, with exactly one interrupt cycle.
- Single step advancing exactly one machine cycle.
- A multi-instruction counter program running in a `JMP 0` loop.
- The HTTP API driving the same RTL simulation rather than a software model.

## Known limitations

- **No waveform capture.** The panel shows live LED and register state; there
  is no signal waveform viewer in this milestone. The README says so and links
  only a panel screenshot.
- The 4 MHz crystal, 7476 divider, 74123 pulse shaping and two-phase analog
  clock generation are not modeled. The simulation clock is the documented
  500 kHz CPU phase clock; `intel_8008_native` handles internal phase
  sequencing.
- TTL loading, rise times, power supply, backplane wiring and board layout are
  not reconstructed. This is a digital functional model.
- No ASCII keyboard / TV Typewriter or other third-party peripherals.
- No physical FPGA or original-hardware validation.
- The 1101 RAM is modeled as zero-wait-state static memory without electrical
  timing.
- Memory above 4 KiB and the second board's eighth output latch are not
  implemented.
- Panel switch types (SPST vs. momentary) and exact memory-board base addresses
  are inferred; every assumption is listed in [`spec/spec.md`](../spec/spec.md).
- No formal proof is included in this milestone.

## Assets and provenance

`assets/web-interface.jpg` is a real headless-browser capture of the running
panel with the counter program loaded and output port 0 active. It was taken
at a 1400x1400 viewport (`chrome --headless=old --screenshot`). No mockup is
used. Original Mark-8 documentation is copyrighted and is not redistributed;
see [`spec/reference/README.md`](../spec/reference/README.md).

## Follow-up

- Add waveform capture of the 8008 bus and panel signals.
- UI/UX polish of the front panel is a separate later stage.
