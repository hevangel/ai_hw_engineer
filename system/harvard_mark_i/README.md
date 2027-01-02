# Harvard Mark I / IBM ASCC (1944)

Producing mathematical tables by hand meant copying every intermediate result. A sequence tape could route one register into another automatically.

[System issue #502](https://github.com/hevangel/ai_engineer/issues/502) · [Historical starting point](https://chsi.harvard.edu/harvard-ibm-mark-1-manual)

## Web interface and waveform

![Harvard Mark I / IBM ASCC after the example with sampled signals](assets/web-interface-waveform.jpg)

**Total two counters.** Follow the three fields on a tape row. They choose the sending counter, receiving counter and operation. Two transfers add 125 and 375 into counter 3. Read 500 on the decimal wheels. Counter 3 appears as line 67 in the shared view.

The screenshot shows the stop after 3 steps. The trace covers the last 3 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/harvard_mark_i/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Unsigned 23-digit BCD counters. Compact teaching tape uses source, destination and control bytes. Control 1 adds, 2 copies, 0 ends. No multiplication or card peripherals.

This is an original teaching input. No period software or manual example has been validated.

Run `system/harvard_mark_i/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
