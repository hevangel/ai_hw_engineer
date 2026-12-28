# LEO I (1951)

Lyons had to turn orders from tea shops into production figures before deliveries left. LEO adapted the EDSAC idea to a business schedule.

[System issue #511](https://github.com/hevangel/ai_engineer/issues/511) · [Historical starting point](https://www.computinghistory.org.uk/sec/46234/LEO-Archive-at-CCH/)

## Web interface and waveform

![LEO I after the example with sampled signals](assets/web-interface-waveform.jpg)

**Fill the tea orders.** Each shop sends a quantity. Add 36 and 48, subtract the 12 already packed and transfer the outstanding 72 to line 13. A transfer clears the accumulator.

The screenshot shows the stop after 5 steps. The trace covers the last 5 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/leo_i/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

EDSAC-style short order demonstration on 17-bit quantities. A S T U E G Z subset. No LEO instruction compatibility or concurrent I/O claimed.

This is an original teaching input. No period software or manual example has been validated.

Run `system/leo_i/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
