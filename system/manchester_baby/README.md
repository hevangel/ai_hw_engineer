# Manchester Baby / SSEM (1948)

Manchester engineers needed to prove that a cathode-ray tube could remember both numbers and orders. Finding a factor forced the store to survive repeated reads and rewrites.

[System issue #504](https://github.com/hevangel/ai_engineer/issues/504) · [Historical starting point](https://curation.cs.manchester.ac.uk/computer50/www.computer50.org/mark1/firstprog.html)

## Web interface and waveform

![Manchester Baby / SSEM after the example with sampled signals](assets/web-interface-waveform.jpg)

**Find a proper factor.** The first order lives on line 1. Read each row from the left, where the low bit comes first. Subtraction tries successively smaller divisors of 18. When Stop lights, line 27 holds 9. Change lines 23 and 24 to −24 and 23 to try 24.

The screenshot shows the stop after 146 steps. The trace covers the last 16 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/manchester_baby/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

All seven operations including both subtract codes. CI advances before fetch. Parallel 32 × 32 store replaces serial regeneration. Tootill revision with smaller input.

The University of Manchester reproduces the July 1948 notebook revision, including its extra restart instructions. The image encodes lines 1–19, uses relative jump 20 on line 8 and initializes 20–24 to −3, 1, 4, −18, 17. Line 27 held the largest proper factor for 3, 7, 16, 18, 24, 25 and 37. The extended test found 131,072 for 262,144 in 2,097,154 orders. Its oracle searches downward using integer remainder.

Run `system/manchester_baby/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
