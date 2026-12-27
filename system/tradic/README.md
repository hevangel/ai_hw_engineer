# Bell Labs TRADIC (1954)

Airborne equipment had strict power and weight limits. Bell Labs built the experimental TRADIC for the US Air Force. The 1954 prototype preceded the lighter airborne version.

[Issue #516](https://github.com/hevangel/ai_engineer/issues/516) · [Reference](https://www.computerhistory.org/siliconengine/transistorized-computers-emerge/)

## Web interface and waveform

![Bell Labs TRADIC after the example with sampled signals](assets/web-interface-waveform.jpg)

**Follow a serial carry.** The demonstration sums three sample readings one bit at a time. Step through the carry pulses and run to store 7 + 5 + 9 at 13. The low bit travels first.

The capture shows the stop after 48 logical steps and the last 16 samples. The trace records the low order bit before each step, two display bits after it and the stop signal.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/tradic/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Put F at line 10 to change the first reading to 15. The new sum is 29.

## Verification and boundaries

Three groups of 16 ticks produce 21, then 29 with the edited input. A fourth register receives the sum.

Illustrative 16-bit serial adder with a fixed control sequence, three input registers and an output latch. Register size, wiring and sample data are teaching choices. No original instruction decoder or flight equipment. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate. This is an original exercise. No period program has been validated.

Run `system/tradic/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
