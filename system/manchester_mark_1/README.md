# Manchester Mark 1 (1949)

Searching for primes meant visiting long tables. A B-line changed the address inside an order so a loop could visit another entry without rewriting itself.

[System issue #506](https://github.com/hevangel/ai_engineer/issues/506) · [Historical starting point](https://curation.cs.manchester.ac.uk/computer50/www.computer50.org/mark1/MM1.html)

## Web interface and waveform

![Manchester Mark 1 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Index a table.** The first order sets B to 2. The next adds the contents of line 12 even though the order names 10. Compare line 10 with line 12 and read 37 on the accumulator and line 13.

The screenshot shows the stop after 4 steps. The trace covers the last 4 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/manchester_mark_1/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Teaching 20-bit halves with opcode, modifier flag and ten-bit address. Set B, add, store and stop only. One modifier, no drum.

This is an original teaching input. No period software or manual example has been validated.

Run `system/manchester_mark_1/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
