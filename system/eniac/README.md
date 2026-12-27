# ENIAC (1945)

Preparing firing tables required repeating small changes in velocity and position thousands of times. ENIAC’s operators used digit cables to carry numbers and program cables to decide when each unit should act. A single transmitter could send the same number to many decimal accumulators.

[Issue #503](https://github.com/hevangel/ai_engineer/issues/503) · [1946 Operating Manual, §2.2](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf) · [ENIAC in Action](https://eniacinaction.com/the-book/supporting-technical-materials/)

## Test the counters

![ENIAC after the first card with M 99999 99998 on accumulator 2 and all twenty receivers connected](assets/web-interface-waveform.jpg)

With Python 3.10+ and Icarus Verilog 12 on PATH, run from the hardware repository root

```sh
python3 system/eniac/host/server.py
```

Open [the console](http://127.0.0.1:8080/) and choose **Tutorial**. The manual’s test checks whether carries travel between the ten decimal counters.

1. Press **First card** to restore the test and transmit 1,111,111,111 eighteen times. This reproduces the screenshot. The right panel shows the second card ready to send.
2. Read one lit lamp per column. M means subtract ten billion from the digits, so M 99999 99998 is −2. Select any of the twenty receivers to check its reading.
3. Press **Step** twice. Adding 1 twice takes the reading through −1 to P 00000 00000. For a variation, reset, deposit 2 at location 22, then run. The new result is +2.

## Wire a calculation

Open **Wire the program**, set Card 1 to 1 and Passes to 5. Replace the stages with

```text
1 A 2 1
C1 A 1 1
```

Choose **Connect and clear**, deposit 2 at location 1, then run. Each pass adds velocity from accumulator 1 to position in accumulator 2, then increments velocity. After ten transmissions the position is 20 and the next velocity is 7. This is a teaching exercise. The program editor also accepts S for subtraction and comma-separated receivers for a shared broadcast.

## Verification and boundaries

Run `system/eniac/scripts/run_all.sh --capture` with Chromium and Python Playwright to reproduce the checks and screenshot. [The independent test](tb/accumulators.py) checks all twenty readings after every transmission.

The [SystemVerilog](src/system_top.sv) implements a restricted stepper and signed decimal accumulator bank. Each step covers a whole transmission. The two constants stand in for card input. The physical reader, independent concurrent chains, multiplier, divider, function tables and pulse timing remain open. The panel is an interpretation of the accumulator front view.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Shared host](../_shared/early/README.md)
