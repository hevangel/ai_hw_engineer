# MIT TX-2 (1958)

Lincoln Laboratory explored how a computer could respond to several devices at once. The later Sketchpad system used this machine for interactive drawings. Here the writer has its own sequence of orders.

[Issue #518](https://github.com/hevangel/ai_engineer/issues/518) · [Reference](https://tx-2.github.io/) · [Program source](https://github.com/TX-2/TX-2-simulator/blob/144ee1846cff391a037816879e93c341e43185bb/assembler/examples/hello.tx2as)

## Web interface and waveform

![MIT TX-2 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Hand off to the typewriter.** The first two orders start writer sequence 66 octal. Each TSD selects a nine-bit quarter. One line uses thirteen transfers. Watch the counter in X1 approach zero and the output repeat.

The capture shows the stop after 229 logical steps and the last 16 samples. The trace records the low order bit before each step, two display bits after it and the stop signal.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/tx_2/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Put A07FFFC at line 66 to start X1 at minus three. The writer should emit four lines before it disconnects.

## Verification and boundaries

The sample produces 16 lines of HELLO, WORLD and disconnects. The modified initial index produces four lines. The comparison checks the entire text and the final connection bit.

The TX-2 simulator Hello tape payload starts at octal 100. SKX, IOS, TSD and JNX are limited to the example. No tape leader execution, full scheduler or Sketchpad. Zero stops the study. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate.

Run `system/tx_2/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
