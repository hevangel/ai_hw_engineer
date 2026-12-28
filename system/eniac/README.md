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

## Multiply two ten-digit numbers

![ENIAC multiplier showing the twenty-digit result for card 82](assets/multiplier.jpg)

Choose **Multiplier card** 82 and press **Load multiplier**. This clears the bank and loads 9,999,999,999 into both accumulators 9 and 10. The exercise follows §2.3 of the [operating manual](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf#page=11) and the accumulator connections in drawing PX-6-311.

1. Press **Step** once. Each 9 × 9 contributes eight tens to accumulators 11–12 and one unit to 13–14.
2. Press **Run** to process the remaining digits and combine the two pairs. Read 99,999,999,980,000,000,001 across 11–12. The signed readout preserves all twenty digits.
3. Try card 83 to see a negative result. We interpret M fields as complement counter readings, so M 11111 11111 represents −8,888,888,889.

For your own factors, open **Wire the program**, enter two signed card values and set Passes to 1. Use the following three stages, then **Connect and clear** and **Run**.

```text
C1 A 9 1
C2 A 10 1
MUL
```

## Scan a function table

![The last of 104 function-table readings on the ENIAC panel](assets/function-table.jpg)

Open **Function table**, select A and press **Load scan**. Close the editor and press **Run** to reproduce the screenshot. Reopen it to inspect the 104 output cards. We supplied squares in A and triangular numbers in B. The [manual’s §2.4](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf#page=12) describes how to check the settings and leaves the actual values to the operator.

Accumulator 1 supplies the argument. The first 96 reads use an offset of −2, covering rows −2 through 93. The last four arguments each get two reads, one at −2 and one at +2. That visits rows 94, 98, 95, 99, 96, 100, 97 and 101. The last card shows 101² = 10,201.

Choose row 101 and change A to −25. Load the scan again and run to verify your change. The editor keeps draft settings in this tab until you reload the page. To use the switches in another calculation, enter `TABLE B 0 5` as a program stage. Each read replaces accumulator 2 and advances the argument.

## Verification and boundaries

Run `system/eniac/scripts/run_all.sh --capture` with Chromium and Python Playwright to reproduce the checks and screenshot. [The independent test](tb/accumulators.py) checks all twenty readings after every transmission.

The [SystemVerilog](src/system_top.sv) implements a restricted stepper, a signed decimal accumulator bank, a full-precision multiplier and one two-bank function table. A broadcast takes one step. Multiplication takes ten digit steps and one combination step. The two constants stand in for card input. The physical reader, independent concurrent chains, product rounding, divider, two additional function tables and pulse timing remain open. The panel is an interpretation of the accumulator front view.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Shared host](../_shared/early/README.md)
