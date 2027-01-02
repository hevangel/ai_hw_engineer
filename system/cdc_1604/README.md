# CDC 1604 (1960)

Engineers could place two 24-bit orders in one core word and use six index registers to move through data. This exercise follows the address calculation used by a scientific program.

[Issue #521](https://github.com/hevangel/ai_engineer/issues/521) · [Reference](https://bitsavers.trailing-edge.com/pdf/cdc/1604/031a_1604_Computer_Vol_1_Description_and_Operation_196012.pdf)

## Web interface and waveform

![CDC 1604 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Follow an indexed pair.** The first half enters 2 into B1. The second loads base 8 plus B1. The next pair adds line 11 and stores the result at 12. Read 42 there. The last order is a selective stop.

The capture shows the stop after 5 logical steps and the last 5 samples. The trace records the low order bit before each step, two display bits after it and the stop signal.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/cdc_1604/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Put 20 at line 10 to change its value to 32. The new result is 47.

## Verification and boundaries

The first half loads B1 with 2. The second fetches 27 from address 10. Adding 15 and storing yields 42. Replacing 27 with 32 yields 47.

Manual-based ENI, LDA, LAC, ADD, SUB, STA and unconditional SLS subset. One’s complement. Stop freezes the order counter before the restart jump. No floating point, interrupts or peripheral channels. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate. This is an original exercise. No period program has been validated.

Run `system/cdc_1604/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
