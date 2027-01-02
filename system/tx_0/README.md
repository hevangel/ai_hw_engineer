# MIT TX-0 (1956)

MIT engineers built TX-0 to try transistor circuits and a large magnetic core store. A program could put points on a screen directly. No framebuffer remembered the picture.

[Issue #517](https://github.com/hevangel/ai_engineer/issues/517) · [Reference](https://opensimh.org/simdocs/tx0_doc.html) · [Program source](https://bitsavers.trailing-edge.com/pdf/mit/tx-0/6M-4789-1_TX0_funcDescr.pdf#page=20)

## Web interface and waveform

![MIT TX-0 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Draw a diagonal.** MIT’s input routine checks a tape block and loads seven orders. They draw 24 points by adding to two packed coordinates. Before Run, click the upper-left part of the tube to aim the pen.

The capture shows the stop after 164 logical steps and the last 16 samples. The trace records the low order bit before each step, two display bits after it and the stop signal.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/tx_0/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Deposit 1008 at line 11. Both increments double, so the trace uses half as many points.

## Verification and boundaries

The MIT input routine loads seven orders into empty locations 0–6. The test compares every order and all 24 plotted points. Doubling the increment produces 12 points. Corrupting the tape sum at 89 causes an early stop at octal 177772 without plotting. Chromium also aims the pen and checks the RTL hit flag.

1956 STO, ADD, TRN, OPR subset with 64K words. R3C consumes prepared 18-bit groups. DIS drives the scope. Pen detection is approximate and separate from the historical input routine. Other I/O and operate combinations are incomplete. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate.

Run `system/tx_0/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
