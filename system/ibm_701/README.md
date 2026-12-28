# IBM 701 (1952)

Aircraft and weapons researchers needed to process large numerical models. The 701 used binary arithmetic and two half-word orders per storage location.

[System issue #512](https://github.com/hevangel/ai_engineer/issues/512) · [Historical starting point](https://opensimh.org/simdocs/i701_doc.html) · [Simulator opcode reference](https://github.com/open-simh/simh/blob/master/I7000/i701_cpu.c)

## Web interface and waveform

![IBM 701 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Sum two quantities.** Read the first pair of orders as clear-and-add followed by add. The next pair saves the sum and stops. Inspect the answer 42 at half-word address 24.

The screenshot shows the stop after 4 steps. The trace covers the last 4 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/ibm_701/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Positive full-word subset using 12-bit half-word addressing. No negative arithmetic, I/O or electrostatic refresh.

This is an original teaching input. No period software or manual example has been validated.

Run `system/ibm_701/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
