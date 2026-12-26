# Zuse Z3 (1941)

Engineers needed to repeat long calculations for aircraft structures. A strip of film chose operations while relays held the numbers.

[System issue #500](https://github.com/hevangel/ai_engineer/issues/500) · [Historical starting point](https://zuse.zib.de/z3)

## Web interface and waveform

![Zuse Z3 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Add two fractions.** Read two positive normalized values, align their exponents and add them. The 22 lamps show sign, seven exponent bits and fourteen fraction bits. The hidden leading one makes 1.5 plus 1.5 equal 3.

The screenshot shows the stop after 4 steps. The trace covers the last 4 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/zuse_z3/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Positive normal addition only. Separate teaching film orders 01 load, 02 add, FF end. Truncation, no exceptional values or relay timing.

This is an original teaching input. No period software or manual example has been validated.

Run `system/zuse_z3/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
