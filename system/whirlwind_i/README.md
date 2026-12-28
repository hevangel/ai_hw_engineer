# Whirlwind I (1951)

Flight simulation demanded quick reactions to changing controls. Parallel arithmetic and a display let an operator see an answer immediately.

[System issue #509](https://github.com/hevangel/ai_engineer/issues/509) · [Historical starting point](https://github.com/gfedorkow/Whirlwind-Instruction-Simulator) · [Program listing](https://github.com/gfedorkow/Whirlwind-Instruction-Simulator/blob/d4f9e50f2af2d03001f2cf56d3e76792e3f29458/Code-Samples/Summary-Report-20-Test-Programs/Ax-squared-plotter-demo.lst)

## Web interface and waveform

![Whirlwind I after the example with sampled signals](assets/web-interface-waveform.jpg)

**Trace six parabolas.** Run the 1949 plotting exercise. For each horizontal position the machine computes x², half x² and a quarter x². It draws each result above and below the axis. Line 2 holds the horizontal coordinate in one’s complement.

The screenshot shows the stop after 9,980 steps. The trace covers the last 16 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/whirlwind_i/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Adaptation of the 1949 Summary Report, p. 37, via the simulator listing. Uses its added QH instruction, fixes the comparison at 6 to CA 51 and restores CA 49 from 53. The panel stops on the first positive addition overflow. Fraction products truncate. Only the orders in this exercise are implemented.

The listing is an adaptation of the third-quarter 1949 report rather than a surviving production tape. The regression compares all 1,536 QD coordinates with signed integer products truncated after each multiply. With a fourfold increment it checks 384 points. The stop is a host exercise boundary implemented in RTL, not an original stop order.

Run `system/whirlwind_i/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
