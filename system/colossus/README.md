# Colossus (1944)

Wartime operators needed to examine very long streams of punched paper. A photoelectric reader scanned a loop repeatedly at electronic speed.

[System issue #501](https://github.com/hevangel/ai_engineer/issues/501) · [Historical starting point](https://www.tnmoc.org/rebuilding-colossus)

## Web interface and waveform

![Colossus after the example with sampled signals](assets/web-interface-waveform.jpg)

**Count the tape frames.** Each step advances one frame. Count the five-channel frames on the strip, then compare the frame counter with the length of the sample. The final marker stops the reader.

The screenshot shows the stop after 13 steps. The trace covers the last 13 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/colossus/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Exhibit of five-channel transport and frame counting only. Synthetic end marker 32. No cipher processing.

This is an original teaching input. No period software or manual example has been validated.

Run `system/colossus/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
