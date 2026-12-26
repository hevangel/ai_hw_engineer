# EDSAC (1949)

Cambridge researchers wanted a shared calculating service. Short orders travelled on punched tape and numbers circulated as pulses in mercury tanks.

[System issue #505](https://github.com/hevangel/ai_engineer/issues/505) · [Historical starting point](https://www.dcs.warwick.ac.uk/~edsac/Home.html) · [Program listing](https://github.com/nishio/EDSAC-on-browser/blob/b1a1c06db81dbce89a15cc6179f57529033b351f/square.txt)

## Web interface and waveform

![EDSAC after the example with sampled signals](assets/web-interface-waveform.jpg)

**Print the squares.** Run the squares table. Each line prints a number, its square and the change from the previous square. At 10 the last two columns read 100 and 19. Watch how the changes grow by two. Line 77 stores twice the square.

The screenshot shows the stop after 59,434 steps. The trace covers the last 16 steps. It samples the low order bit before each edge and the low two display bits and stop signal afterwards.

## Run

From the hardware repository root with Python 3.10+ and Icarus Verilog 12 on PATH, run

```sh
python3 system/edsac/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset**, then **Run** to reproduce the screenshot. Use `--port 8081` to run another machine alongside it. The example is included and needs no ROM.

## Verification and boundaries

This is a first functional study in [SystemVerilog](src/system_top.sv) with no microprocessor model. The panel illustrates the operating principle. Its layout and timing are interpretive.

Preloaded Squares at 31 with constant P1S at 4. Short orders A S T U H V L R E G O Z, 71-bit accumulator. No Initial Orders loader, long arithmetic or delay timing.

The image transcribes the linked Squares binary rows 31–122. Location 4 contains P1S left by the bootstrap. The test compares all 100 printed triples against n, n² and 2n−1 and repeats with a limit of ten. Teleprinter decoding handles the digits and spacing in that program only.

Run `system/edsac/scripts/run_all.sh` for simulation. Add `--capture` with Python Playwright and Chromium installed to exercise the browser and refresh the screenshot.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Common host](../_shared/early/README.md)
