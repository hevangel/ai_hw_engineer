# IBM 1401 (1959)

Businesses replacing punched-card tabulators needed to print records without rewiring each job. On the 1401 a word mark identifies a field boundary. Data can occupy exactly as many characters as the job needs.

[Issue #519](https://github.com/hevangel/ai_engineer/issues/519) · [Reference](https://ibm1401.computerhistory.org/) · [Program source](https://ibm-1401.info/80-80Lister.html)

## Web interface and waveform

![IBM 1401 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Run a one-card listing program.** The first card sets word marks and copies its own printing loop above the input area. A read replaces the first 80 characters. A move fills the printer area, then a write sends a line to paper. The empty hopper ends the run.

The capture shows the stop after 1,127 logical steps and the last 16 samples. The trace records the low order bit before each step, two display bits after it and the stop signal.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/ibm_1401/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Reset and put 33 at line 100 to change the first letter of the first input card to C. Run and compare the printed line.

## Verification and boundaries

The one-card program emits ALPHA, BETA and TOTAL records in order. Replacing the first character with C changes only the first printed line. Chromium also loads NORTH, SOUTH and WEST through the reader and compares the complete output.

Van Snyder’s one-card lister. SW, LCA, chained CS, read and write with branch. Fixed widths for the listed instruction forms. The host supplies the first card with its initial word mark. An empty hopper stops instead of waiting. No general decimal arithmetic. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate.

Run `system/ibm_1401/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
