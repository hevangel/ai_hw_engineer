# ENIAC accumulator checks

The [1946 Operating Manual](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf), §2.2, printed pages 7–8, specifies the two cards and the intermediate and final readings. The simulation uses ten significant figures and broadcasts to all twenty accumulators.

| Transmission | Card | Counter reading | Signed value |
| --- | --- | --- | --- |
| 18 | 1111111111 | M 99999 99998 | −2 |
| 19 | 0000000001 | M 99999 99999 | −1 |
| 20 | 0000000001 | P 00000 00000 | 0 |

[The test](../tb/accumulators.py) uses integer multiplication and reduction modulo 20 billion independently of RTL decimal carries. All 400 comparisons passed. Changing the second card to 2 gave +2. Additional tests covered negative cards, S transmission, selected receivers, repeated stages, invalid digits and invalid connections.

```sh
system/eniac/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh eniac
```

Icarus executed the manual program. Chromium captured [the first checkpoint](../assets/web-interface-waveform.jpg) and exercised the two-stage motion wiring at phone width. Verilator lint and Yosys coarse synthesis passed. The tests establish the numerical readings at transmission boundaries. They do not establish individual pulse timing or complete ENIAC compatibility.

## High-speed multiplier

Section 2.3 on pages 8–9 gives 85 card settings and a choice of ten- or twenty-digit comparison. We used full precision and compared each result with Python integer multiplication. The single-card exercise preloads the factor accumulators and reads the product pair directly. It interprets M fields using the accumulator complement convention.

All 85 settings passed. The [card 82 capture](../assets/multiplier.jpg) shows the largest positive pair. The regression also checks the first partial products, zero, the unrepresentable positive overflow, 100 seeded random signed pairs, consecutive MUL stages and transmission of the low half to a later stage. Browser checks cover card 82 at desktop width and negative card 83 at phone width.

The model uses ten digit steps and one combination step. These are functional boundaries. Timing, rounding and mechanical card handling remain unverified.

## Function table

The §2.4 scan produced 104 readings per bank on all three tables. All 624 uniquely labelled switch settings matched the integer reference. The test compared every bank, row and value against the expected order, including the alternating final eight reads. Separate programs exercised offsets −2 through +2, signed six-digit switches and forwarding a table result to another accumulator.

The [desktop capture](../assets/function-table.jpg) shows the last square. The narrow browser test changed row 101 to −25, checked the first square and verified the changed final result and deck length. The [three-table comparison](../assets/three-tables.jpg) read 4, 5 and 2 at the same row. A phone-width edit produced 4, −17 and 2. A separate test returned to table 3 after reading tables 1 and 2, checking the card labels across stage transitions. Reserved selector 3, invalid switch addresses and malformed images were rejected. The host renders a simplified output card and retains the last 200 records. No physical punch timing is claimed.

## Fractional division and square root

The §2.5 exercises are original test inputs. The tests compare 160 divisions and 180 square roots with independent integer calculations across five places settings and both round-off settings. They check the pre-rounding residual, number of logical steps, and answer, including half-digit boundaries. Invalid ratios, zero divisors and negative radicands fault. A chained program transfers the quotient to accumulator 20.

The browser test checks 0.2 ÷ 0.3 at desktop width and √0.5 on the narrow layout. The [capture](../assets/divider.jpg) shows 64 logical steps for the quotient. The model tracks setup, trial subtractions and accepted digits. Comparison against the original neon schedule in PX-10-111 remains open.

## Reader and constant transmitter

The reconstructed §2.6 deck exercised A/B, C/D, E/F and G/H, first positive and then negative. All 64 transmitter readings and 64 receiving accumulator values matched after 704 logical steps. The [capture](../assets/reader.jpg) shows the last pair. Separate tests covered mixed digits, signed subtraction, J and K, fan-out, an empty hopper, conflicting punches and misplaced minus holes.

The manual describes a test procedure and leaves wiring choices to the operator. The implementation checks decimal results with a fixed sign column. It does not verify relay waveforms or mechanical operation.

## Continuous multiplier deck

The [full-deck capture](../assets/multiplier-deck.jpg) shows the second comparison method from §2.3. Each pass used 80 column reads, two factor replacements, eleven multiplication steps and two output transfers. The run completed 85 passes in 8,075 logical steps without a reset. All 85 output records agreed with independent Python integer products and the browser’s BigInt comparison. The first card’s output was split across simulator calls to check that the tray waits for both words. Invalid punch settings, a negative low word and invalid clear-receive counts faulted. The comparison covers full-precision numerical results. Printer mechanics and punch timing remain open.

## Printer and gang punch

The [printer capture](../assets/printer.jpg) uses teaching values and the original PX-12-301 group connections. The independent test constructs expected holes from decimal magnitudes and signs. It checks all 80 columns across 12 consecutive cards, including a batch break one column before the first card completes. It also covers disabled magnets, two uncoupled negative halves, a carry across ten trailing zeroes, invalid printer controls and reset. The browser exercise uses two broadcasts followed by 80 logical column steps. Its phone-width variation disables group 3 and checks that group 2 still receives the carry.

The model substitutes the pass number for the five master programmer decades and assumes fixed sequential plugboard connections. The tests do not cover mechanical feed, row timing or the emitter hubs.
