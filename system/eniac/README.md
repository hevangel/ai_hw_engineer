# ENIAC (1945)

Computing firing tables required thousands of small changes in position and velocity. Cables connected decimal accumulators into a calculation that could repeat.

[System issue #503](https://github.com/hevangel/ai_engineer/issues/503) · [Historical starting point](https://eniacinaction.com/the-book/supporting-technical-materials/)

## Web interface and waveform

![ENIAC after the example with sampled signals](assets/web-interface-waveform.jpg)

**Track a moving object.** Start with velocity 2 and position 0. Each pulse adds velocity to position and then increases velocity by 1. Five pulses give 2 + 3 + 4 + 5 + 6. Check accumulator 2 for 20.

The screenshot shows the stop after 5 steps. The trace covers the last 5 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/eniac/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Fixed patch for a finite difference table. Twenty ten-digit BCD accumulators, positive pulses only. No general programmer or function tables.

This is an original teaching input. No period software or manual example has been validated.

Run `system/eniac/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
