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

Open **Function tables**, select table 1 and bank A and press **Load scan**. Close the editor and press **Run** to reproduce the screenshot. Reopen it to inspect the 104 output cards. We supplied squares in A and triangular numbers in B. The [manual’s §2.4](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf#page=12) describes how to check the settings and leaves the actual values to the operator.

Accumulator 1 supplies the argument. The first 96 reads use an offset of −2, covering rows −2 through 93. The last four arguments each get two reads, one at −2 and one at +2. That visits rows 94, 98, 95, 99, 96, 100, 97 and 101. The last card shows 101² = 10,201.

Choose row 101 and change A to −25. Load the scan again and run to verify your change. The editor keeps draft settings in this tab until you reload the page. To use the switches in another calculation, enter `TABLE B 0 5` as a program stage. Each read replaces accumulator 2 and advances the argument.

## Compare the same row on three tables

![Output cards from three independent tables at row 2](assets/three-tables.jpg)

In **Function tables**, choose bank A, press **Compare row 2**, then **Run**. Each read advances the argument. The program reduces the offset by one each time to stay on row 2. Open **Wire the program** to see the three stages.

| Stage | Meaning of the sample switches | Output |
| --- | --- | --- |
| `TABLE 1 A 2 1` | Square of 2 | 4 |
| `TABLE 2 A 1 1` | Next square minus this one, 9 − 4 | 5 |
| `TABLE 3 A 0 1` | Change in that difference, 7 − 5 | 2 |

Try setting table 2, row 2, bank A to −17. Compare again. Only the middle card changes because the switches on each table are independent. Bank B provides the same exercise with triangular numbers. The differences are preloaded examples. Editing a value does not recompute the other tables.

The table number is optional in existing programs. `TABLE B 0 5` and `TABLE 1 B 0 5` are equivalent.

## Divide and extract square roots

![Fractional divider after calculating 0.2 divided by 0.3](assets/divider.jpg)

Open **Divider and square rooter** and press **Load problem**. This clears the bank and sets up 0.2 ÷ 0.3. The manual’s [§2.5](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf#page=13) recommends checking individual problems. We chose these inputs and used the controls in drawing PX-10-301.

1. **Step** once to set up the unit. Six successful subtractions advance the trial lamp to 6. The next step accepts that digit. The trace shows when the unit is busy and the low two bits of the trial count.
2. **Run** to finish. The quotient is 0.666666667. The 10-place setting reserves one leading position, leaving nine fractional digits. At 4 places the two round-off settings give 0.667 (RO) and 0.666 (NRO).
3. Choose **Square root**, enter 0.5 and restore 10 places and RO. Load and run again. The answer is 0.707106781. Accumulator 5 holds twice the root, 1,414,213,562 billionths.

The editor accepts `DIV 10 RO` and `ROOT 10 NRO` as stages. Accumulator 3 supplies the numerator or radicand, and 5 supplies the divisor. Enter fractions in billionths. The magnitude of the numerator must be less than the divisor magnitude, which must be less than one. The quotient goes to 2, twice the root to 5 and the unsigned residual before rounding to 3.

## Compare a full deck of products

![ENIAC after the 85-card multiplier run, showing the signed output tray and paired product accumulators](assets/multiplier-deck.jpg)

Choose **Load 85 multiplier cards**, then **Run**. The second method in [§2.3, printed page 9](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf#page=12) calls for recording each product and comparing it with a reference deck. The tray shows the newest card first. Scroll down to inspect earlier results. Cards 83 and 84 should agree because only the order of the two factors changes. Card 85 uses two negative factors and gives 79,012,345,680,987,654,321.

The fixed wiring for all 85 passes is

```text
READ
A R 9 1
B R 10 1
MUL
PUNCH
```

For a small example put `12 -3 - - - - - -` in the hopper, enter this wiring under **Wire the program**, set Passes to 1 and select **Connect and clear**. Each R replaces a factor. After **Run**, the output tray should show −36. PUNCH sends the signed high word first and then the ten low digits. The browser keeps all twenty digits exact.

## Read an 80-column card

![Eighth diagnostic card with minus punches over the leading nines of groups G and H](assets/reader.jpg)

Open **Card reader and constant transmitter**, choose **Load §2.6 test** and press **Step** ten times. The first lamp lights as group A fills. Each card holds eight numbers. The 1946 operators punched nines in two groups at a time to exercise all four weighted channels without weakening an entire row of paper.

Press **Run**. After four positive cards and four with minus punches, groups G and H hold M 00000 00001. Select accumulator 7 or 8 to verify −9,999,999,999. A minus hole on the card marks a negative magnitude. The transmitter converts that magnitude to the counter representation.

For a smaller calculation, replace the hopper with `12 -3 - - - - - -`. Under **Wire the program** choose one pass and enter

```text
READ
A A 2 1
B A 2 1
```

Choose **Connect and clear**, select accumulator 2 and run. A and B supply 12 and −3, giving 9. **Feed deck** instead connects READ and UNLOAD, a shortcut that clears and fills counters 1–8 in turn for visual inspection. Each line holds eight signed integers or dashes for blank fields. The editor accepts up to eight custom cards. The built-in multiplier test uses all 85 slots.

## Print an 80-column result

![ENIAC printer exercise with the original group wiring and an 80-column result card](assets/printer.jpg)

The printer controlled an IBM gang punch. Operators could take a result card to a separate machine to list or check the numbers. The [printer drawings](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf#page=43) show sixteen groups of five digits and switches to couple neighboring groups.

1. Open **Printer and IBM gang punch** and press **Load printer exercise**. Step twice to place two teaching values in accumulators 13–20, then **Run**.
2. Read the second and third groups together. The first minus hole sits above the digit 1. Accumulator 13 holds M 87655 00000, so the punched magnitude is 12345 00000. Coupling lets the carry cross the five trailing zeroes.
3. Clear **Print** on group 3, press **Connect and clear** in the printer panel, then **Run**. The third group now has five blank columns. It still passes the carry to group 2.

Add `PRINT` to custom wiring to capture the original group connections. H and L select high and low halves. Group 1 uses the current pass in place of the master programmer decades. The tray shows newest cards first. Each dot marks an unpunched column. The simulation uses straight-through column wiring and puts a minus indication on the first column of a field. `PUNCH` remains a separate shortcut for the multiplier pair.

## Verification and boundaries

Run `system/eniac/scripts/run_all.sh --capture` with Chromium and Python Playwright to reproduce the checks and screenshot. [The independent test](tb/accumulators.py) checks all twenty readings after every transmission.

The [SystemVerilog](src/system_top.sv) implements a restricted stepper, a signed decimal accumulator bank, a full-precision multiplier, a fractional divider and square rooter, and three two-bank function tables. A broadcast takes one step. Multiplication takes ten digit steps and one combination step. The original counter test uses two presets. The reader uses fixed ten-column groups with the minus punch in the first column. Mechanical feed, split reader groups, arbitrary printer plugboard routing, independent concurrent chains, product rounding, simultaneous table transfers and pulse timing remain open. The panel is an interpretation of the accumulator front view.

[Specification](spec/spec.md) · [Implementation plan](plans/implementation_plan.md) · [Test plan](plans/testplan.md) · [Results](report/final_report.md) · [Shared host](../_shared/early/README.md)
