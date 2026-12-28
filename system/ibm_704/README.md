# IBM 704 (1954)

Scientists wanted to work across many scales and traverse arrays. The 704 added floating point and three index registers to a 36-bit machine.

[System issue #514](https://github.com/hevangel/ai_engineer/issues/514) · [Historical starting point](https://sky-visions.com/ibm/ibm704_soft.shtml) · [Simulator opcode reference](https://github.com/simh/simh/blob/master/I7094/i7094_cpu.c)

## Web interface and waveform

![IBM 704 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Select an array entry.** The index register starts at zero. A load index order picks up 2. Tagged address 12 then selects 10 by subtraction. Add 15 and check that location 13 receives 42.

The screenshot shows the stop after 5 steps. The trace covers the last 5 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/ibm_704/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Positive integer CLA, ADD, STO, LXA and HTR subset. Index tags combine by OR. No floating point, channels or traps yet.

This is an original teaching input. No period software or manual example has been validated.

Run `system/ibm_704/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
