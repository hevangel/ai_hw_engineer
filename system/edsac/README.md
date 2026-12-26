# EDSAC (1949)

Cambridge researchers wanted a shared calculating service. Short orders travelled on punched tape and numbers circulated as pulses in mercury tanks.

[System issue #505](https://github.com/hevangel/ai_engineer/issues/505) · [Historical starting point](https://www.dcs.warwick.ac.uk/~edsac/Home.html) · [Program listing](https://github.com/nishio/EDSAC-on-browser/blob/b1a1c06db81dbce89a15cc6179f57529033b351f/square.txt)

## Web interface and waveform

![EDSAC after the example with sampled signals](assets/web-interface-waveform.jpg)

**Print the squares.** The first 31 orders turn holes in paper tape into instructions. Run to print each number, its square and the change from the previous square. At 10 the last two columns read 100 and 19. Line 77 stores twice the square.

The screenshot shows the stop after 62,826 steps. The trace covers the last 16 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/edsac/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Initial Orders 1 and Squares. The reader accepts five-channel symbols. Short arithmetic, long transfer, shifts and printing run in RTL. No delay-line timing or general long arithmetic.

The 31 [Initial Orders](https://github.com/nishio/EDSAC-on-browser/blob/b1a1c06db81dbce89a15cc6179f57529033b351f/initial_order.txt) read 348 frames in 3,392 orders. All 92 loaded words match the linked listing before execution. The test compares all 100 printed triples against n, n² and 2n−1 and repeats with a limit of ten. Teleprinter decoding handles the digits and spacing in that program only.

Run `system/edsac/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)

## Change the tape

Open Paper tape and change the second P100S (just before E95S) to P10S. Press Mount, then Run. The last line should read 10, 100 and 19. Reset restores the full tape. Open **Full teleprinter roll** to inspect every row.
