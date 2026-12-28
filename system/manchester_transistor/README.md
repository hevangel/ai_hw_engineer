# Manchester Transistor Computer (1953)

A 1953 experiment tested whether transistors could replace unreliable valves. The drum doubled as working storage. An order specified where to go next so that another rotation could sometimes be avoided.

[Issue #515](https://github.com/hevangel/ai_engineer/issues/515) · [Reference](https://www.curation.cs.manchester.ac.uk/computer50/www.computer50.org/kgill/transistor/trans.html)

## Web interface and waveform

![Manchester Transistor Computer after the example with sampled signals](assets/web-interface-waveform.jpg)

**Catch the next order.** One step turns the drum by one slot. Follow the load at 0, addition at 9 and store at 17. The sum of 23 and 19 lands in slot 24.

The capture shows the stop after 26 logical steps and the last 16 samples. The trace records the low order bit before each step, two display bits after it and the stop signal.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/manchester_transistor/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Reset and put 1F at 8. Run again. The new first operand is 31 so the sum becomes 50.

## Verification and boundaries

The default image visits slots 0, 8, 9, 16, 17, 24 and 25, including data waits. It stops in 26 ticks. The second run changes 23 to 31 and stores 50.

Prototype geometry. Four 11-bit syllables hold a teaching function, operand, next address and spare bits. Parallel load, add, subtract, store and stop only. No historical opcode or serial timing claim. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate. This is an original exercise. No period program has been validated.

Run `system/manchester_transistor/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
