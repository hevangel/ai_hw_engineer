# EDA tool qualification

The [root Dockerfile](../Dockerfile) builds the full EDA image. This directory
holds its functional checks, source fixtures, and reference outputs.
See the [release manifest](../docs/toolchain-releases.md) for tool pins and
[the documentation index](../docs/README.md) for usage guides.

## Build and check

Run from the repository root with the pinned UVM submodule initialized.

```sh
git submodule update --init libs/uvm
docker build -t ai-hw-engineer .
docker run --rm -v "$PWD:/workspace" ai-hw-engineer \
    python3 eda_tools/check_eda_tools.py
```

List groups with `python3 eda_tools/check_eda_tools.py --list`. Use
`--tools nvc,ghdl` for a focused run or `--tools icarus` for the simulator and
VPI regressions. Selecting `interop` also runs NVC and SystemC to generate the
waveforms it reads. The Apple II image runs the Icarus group as a build gate.

The runner records commands, exit status, logs, and pass/fail results. A probe
failure makes it exit nonzero. Each run writes into its own directory under
`scratchpad/eda-audit/` by default, and `results.json` at the work directory
root points to the latest run's logs. Use `--work-dir` to change the output
directory.

## Check coverage

| Groups | Exercised workflows |
| --- | --- |
| `xezim`, `uvm`, `uvm-versions` | SystemVerilog simulation and fatal exit, UVM factory and phase execution, positive and fatal reporting, and the UVM 1.2, 1800.2-2017, and 1800.2-2020 profiles |
| `verilator`, `verible` | Verilator compilation, asserted simulation, FST and coverage output. Verible formatting, lint and parser diagnostics |
| `yosys`, `eqy`, `sby`, `compat` | Synthesis and hierarchy checking. Equivalent and inequivalent implementations. Bounded checking, induction, cover, an intentional counterexample, and Z3, Yices and ABC engine compatibility |
| `surfer`, `interop` | Surver opens VCD and FST waveforms, serves status, and rejects invalid tokens |
| `nvc`, `ghdl` | VHDL analysis, elaboration and simulation, shared expected output, waveform generation, expected errors, and an NVC VHPI plugin |
| `systemc` | C++ compile and link, delta cycles, FIFO, reset, VCD tracing and expected failures |
| `icarus` | Four-state and counter simulation, C and C++ packaged VPI helper, direct C VPI build, module loading and expected failures |
| `versions`, `java` | NVC, GHDL, Icarus and SystemC installation checks, plus compilation and execution of a Java oracle fixture |

The waveform tests exercise the headless server. Browser UI and mixed-language
co-simulation require separate verification.

## Reference inputs

- [`fixtures/`](fixtures) contains the original suite's SystemVerilog, C, C++,
  waveform, and Java inputs.
- [`nvc/corpus/`](nvc/corpus) is the shared VHDL corpus. Both simulators compare
  against the same `expected.txt` files. GHDL's completion banner is filtered.
  NVC and GHDL also run their tool-specific inputs under
  [`nvc/`](nvc) and [`ghdl/`](ghdl).
- [`systemc/`](systemc) contains C++ simulations and expected failures. SystemC
  informational messages are filtered before the stdout comparison.
- [`icarus/`](icarus) contains the Verilog corpus, VPI plugin and negative inputs.
  The runner filters Icarus's `$finish` informational line when comparing output.

Where a case includes `reference.py`, it derives the expected output from an
independent model. Other cases state the expected behavior in the source. The
NVC lowercase result for `boolean'image(true)` is a recorded observation used by
the differential test. The shared corpus can also be used to qualify the
separately tracked NVC and SystemC Rust ports.

The original base and overlay results are linked in the
[historical qualification report](../docs/eda-tool-qualification.md).
