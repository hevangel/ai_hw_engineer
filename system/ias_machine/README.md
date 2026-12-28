# IAS machine (1951)

Scientific calculations at Princeton needed a reusable store for data and instructions. Two orders fit side by side in a single word.

[System issue #507](https://github.com/hevangel/ai_engineer/issues/507) · [Historical starting point](https://www.ias.edu/ideas/electronic-computer-project)

## Web interface and waveform

![IAS machine after the example with sampled signals](assets/web-interface-waveform.jpg)

**Pack two orders.** Step twice. The left order loads 27 and the right adds 15 without moving to another word. The next left order stores 42 at 12. The right order stops the demonstration.

The screenshot shows the stop after 4 steps. The trace covers the last 4 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/ias_machine/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Textbook IAS format with 21 order types and a teaching stop. Signed two’s-complement integer arithmetic, no drum or historical timing.

This is an original teaching input. No period software or manual example has been validated.

Run `system/ias_machine/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)

## Inspect the two halves

Reset and open Order editor. Keep word 0 and its left order. Change the right order to Divide, address 11. Press Write pair, then Run. Dividing 27 by 15 leaves quotient 1 in MQ and remainder 12 in AC. The next order stores that remainder at 12.
