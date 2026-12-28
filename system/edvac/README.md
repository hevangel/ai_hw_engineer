# EDVAC (1951)

A ballistic calculation required a sequence of operations on different quantities. EDVAC could specify both operands, the destination and the following instruction together.

[System issue #508](https://github.com/hevangel/ai_engineer/issues/508) · [Historical starting point](https://archives.upenn.edu/collections/finding-aid/upd8_4/)

## Web interface and waveform

![EDVAC after the example with sampled signals](assets/web-interface-waveform.jpg)

**Follow four addresses.** Follow the four addresses. The first addition sends 12 + 8 to 12 and jumps to order 3. That order subtracts 8 and sends 12 to location 13. Watch which orders are skipped.

The screenshot shows the stop after 3 steps. The trace covers the last 3 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/edvac/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

44-bit teaching layout with four ten-bit addresses and a four-bit function. Add, subtract and stop only. Parallel store and modular integers.

This is an original teaching input. No period software or manual example has been validated.

Run `system/edvac/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
