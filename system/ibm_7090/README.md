# IBM 7090 (1959)

Scientific jobs often repeat one calculation across a table. An index register saved programmers from rewriting the address of each order. Large jobs could also overlap computation with channel transfers.

[Issue #520](https://github.com/hevangel/ai_engineer/issues/520) · [Reference](https://opensimh.org/simdocs/i7090_doc.html) · [Program source](https://bitsavers.trailing-edge.com/pdf/ibm/7090/22-6528-4_7090Manual.pdf#page=111)

## Web interface and waveform

![IBM 7090 after the example with sampled signals](assets/web-interface-waveform.jpg)

**Check a block of 300 words.** IBM’s manual uses two orders to loop over a block. X1 starts at 300. Subtract it from 1000 to find the first word at 700. TIX reduces X1 until the last word at 999. The logical sum of 1 through 300 goes to 1000.

The capture shows the stop after 604 logical steps and the last 16 samples. The trace records the low order bit before each step, two display bits after it and the stop signal.

## Run

Install Python 3.10+ and Icarus Verilog 12, then run from the hardware repository root.

```sh
python3 system/ibm_7090/host/server.py
```

Open [the panel](http://127.0.0.1:8080/) and choose **Tutorial**. Press **Reset** and **Run** to reproduce the screenshot. No firmware is required. Pass `--port 8081` if another panel occupies 8080.

Reset and deposit 1FC008003 at line 100. This sets X1 to 3. Only the last three values contribute, giving 298 + 299 + 300 = 897.

## Verification and boundaries

The loop reads addresses 700 through 999, storing 45,150 at 1000. The shorter case reads 997 through 999, storing 897 in ten steps. The oracle uses integer sums and checks the final fetch sequence.

Figure 94 with prepared positive inputs and an added HTR stop. AXT, CLM, ACL, TIX and SLW. The 36-bit logical sum wraps the end carry. No extra accumulator sign or overflow positions, floating point, channels or IBSYS. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate.

Run `system/ibm_7090/scripts/run_all.sh` for simulation. Add `--capture` with Chromium and Python Playwright installed to exercise the controls and refresh the image.

[SystemVerilog](src/system_top.sv) · [Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Report](report/final_report.md) · [Shared host](../_shared/early/README.md)
