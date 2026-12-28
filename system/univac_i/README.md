# UNIVAC I (1951)

The US Census Bureau had millions of records to count. Tape reels brought alphanumeric records to a machine built around decimal arithmetic.

[System issue #510](https://github.com/hevangel/ai_engineer/issues/510) · [Historical starting point](https://emulators.org/emulator/univac-1/)

## Web interface and waveform

![UNIVAC I after the example with sampled signals](assets/web-interface-waveform.jpg)

**Combine census records.** Read two groups of twelve digits. Add the two population counts of 1250 and 875 and write the total to record 12. The result should be 2125.

The screenshot shows the stop after 4 steps. The trace covers the last 4 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/univac_i/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Positive numeric records only. Twelve BCD digits, compact teaching orders for read, add, write and stop. No character conversion or block buffering.

This is an original teaching input. No period software or manual example has been validated.

Run `system/univac_i/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
