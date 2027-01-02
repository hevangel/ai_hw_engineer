# ENIAC accumulator bank

[Issue 503](https://github.com/hevangel/ai_engineer/issues/503) · [Burks and Huskey, ENIAC Operating Manual, June 1946](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf)

## Source and assumptions

Section 2.2, printed pages 7–8, specifies two positive cards with all ten significant figures. The master programmer sends 1111111111 eighteen times, then 1 twice. The specified readings are M 99999 99998 and P 00000 00000. We connect all twenty accumulators. The front view on PDF page 20 informs the decade lamp layout. The cards are preloaded.

Each accumulator holds ten decimal counters and a P/M sign flip-flop. A carry beyond the tenth digit toggles the sign. The arithmetic ring has modulus 20,000,000,000. M means subtract 10,000,000,000 from the digit field. S transmission inverts the sign, takes the nine’s complement and injects a units carry. One enabled edge models a whole transmission including carries. All recipients sample the same source simultaneously.

## Maintenance map

Locations 1–20 hold accumulators and 21–22 hold card constants. Bits 39–0 are packed BCD and bit 40 is M. Location 23 holds the pass count (1–99). Locations 24–31 hold eight switch settings. These fields encode the simulator wiring.

| Bits | Setting |
| --- | --- |
| 19–0 | Recipient mask, bit 0 for accumulator 1 |
| 24–20 | Source 1–22 or reader group 23–30 |
| 25 | S output when set, A otherwise |
| 32–26 | Transmission count, 1–99 |
| 33 | End of chain, repeat from stage zero or stop |

Synchronous reset clears the sequencer. The host clears and deposits the patch. Invalid digits, out-of-range controls, empty fan-out, self-connections and unterminated chains fault. This restricted stepper omits parallel independent chains, card transport and pulse timing.

## High-speed multiplier

The same manual, §2.3 (pp. 8–9) and drawing PX-6-311 (PDF p. 34), supplies the test cards and accumulator connections. We choose the full twenty-digit comparison option. Interpret M fields as signed counter readings, so M 11111 11111 denotes −8,888,888,889. Also test signed-magnitude card inputs independently. The host presets factors in accumulators 9 and 10 for single-card use. The editor can instead route values there in preceding stages.

A simulator MUL stage sets bit 34, optionally bit 33 for end of chain, with all remaining bits zero. Each of ten steps takes one multiplier digit from the left. Multiply it by all ten multiplicand digits, accumulating the tens in 11–12 and units in 13–14. Shift prior partials one decimal place per step. The first step discards stale partials. Step eleven combines the pairs into 11–12, clears 13–14 and advances the chain. Only the high word carries the sign. For each negative operand subtract the other raw digit field from the upper half, implementing complement multiplication modulo ten to the twentieth power. The one unrepresentable positive result, (−10¹⁰)², faults.

These logical steps omit pulse timing, selectable significant figures, rounding, card transport and automatic factor clearing. Keep factors unchanged during a multiplication.

## Function table

Section 2.4 on pp. 9–10 prescribes 96 reads at offset −2, then four pairs of reads at −2 and +2. We start accumulator 1 at zero, use its last two digits as the argument and advance it after each single read or completed pair. The row sequence is −2 through 93, then 94, 98, 95, 99, 96, 100, 97, 101. Accumulator 2 receives each value with clear. The host records it after the edge, standing in for the printer and punch.

Each of the three tables has 104 rows with two signed six-digit banks. Maintenance addresses 32–239, 240–447 and 448–655 select tables 1–3. Each range holds A then B, in ascending row order, with sign in bit 24 and six magnitude digits in bits 23–0. Table 1 holds squares and triangular numbers. Tables 2 and 3 hold their first and second forward differences. These are teaching values. The manual specifies the access procedure and leaves values to the operator.

A TABLE stage sets bit 35. Bits 6–5 select the table (zero-based, code 3 faults). The completed transfer latches that selection into display bits 70–69 so the host can label the card after a stage transition. Bit 0 selects B, bits 3–1 encode offset plus two and bit 4 enables paired offsets −2 and +2. Bits 32–26 count reads, including both reads of each pair. Bit 33 ends the chain. A read includes argument selection, transfer and capture in one step. The model omits simultaneous table reads, interpolation, constant switch columns and detailed timing.

## Divider and square rooter

The [Operating Manual](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf#page=13), §2.5, recommends stepping through test problems. It supplies no numerical deck. Drawing PX-10-301 (PDF p. 37) describes the places and round-off switches, the leading guard decade and transmission of twice the root. PX-10-307 (p. 38) connects quotient accumulator 2, numerator 3 and denominator/root 5. We model the ten-digit configuration with nine implied decimal places. The examples and arithmetic algorithm are reconstruction choices.

The maintenance setting uses bit 36 for the unit, bit 5 for root, bit 4 for round-off and bits 3–0 for places (4, 7, 8, 9 or 10). Bit 33 ends the chain. Other stage bits are zero. DIV takes signed fractions with |A3| < |A5| < 1 and stores the quotient in A2. ROOT takes 0 ≤ A3 < 1 and stores twice the root in A5. The guard decade counts toward places. At completion A3 contains the unsigned pre-rounding residual as an integer. Invalid inputs fault.

One setup edge precedes successive trial subtractions and digit commits. Division brings down one decimal place at a time. Square root brings down pairs and subtracts successive odd increments to build a square. The working residual and prefix are binary integers. Accepted digits go to the decimal accumulators. Round-off selects nearest with ties away from zero, otherwise truncate. The trial lights show logical steps. This does not reproduce the original non-restoring circuits, individual neon patterns, interlocks or addition-time schedule.

## Reader and constant transmitter

Manual §2.6, pp. 10–11 and drawing PX-11-305 (PDF p. 42) describe a relay store and minus-controlled coding cams. Choose fixed full-width groups A–H, most significant digit first, with row 11 in the first column for minus. A blank column reads as zero. For each negative magnitude form a ten's complement including the units correction. Treat negative zero as zero. Use packed decimal in place of the four weighted relay channels. J and K are aliases for preset constants C1 and C2.

READ (bit 37) scans 80 columns in 80 logical steps. Sources 23–30 select A–H after a successful read. UNLOAD (bit 38) is a teaching shortcut for eight successive clear-and-receive operations into accumulators 1–8. Both stages permit only the end flag in addition to their selector. Empty reads, conflicting punches and premature transmissions fault. Display bits 77–71 count completed cards and 84–78 give deck size.

Above the regular reset window, 663 holds deck size, 664–671 expose signed transmitter outputs and 672–7471 hold 85 cards of 80 column masks. Bits 0–9 select rows 0–9 and bit 10 selects row 11. Reset invalidates the hopper and clears the relay store. Deposit all columns before enabling a fresh deck. This models a fixed plugboard without transport delays, split fields, master card retention or pulse timing.

## Continuous multiplier diagnostic

Use the second comparison method on printed p. 9 of the [manual](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf#page=12). Run all 85 cards through groups A and B. Preserve the single-card exercise's P/M interpretation by punching −8,888,888,889 for M 11111 11111. Other fields remain blank. Extend the hopper to 85 cards at 672–7471. Display bits 77–71 count completed cards and 84–78 give deck size. The free-text editor remains limited to eight cards.

Bit 39 selects a clear-before-receive transfer (R in the editor), once per recipient, so the next factors replace the previous pair. Bit 40 alone, optionally with end bit 33, selects PUNCH. Two edges transmit the signed high word from 11 and the ten low digits from 12. Bits 86–85 indicate high (1), low (2) or idle (0), with data in 40–0. The host joins these records into a signed decimal listing for comparison. Keep both accumulators stable while punching. This output represents a logical product card, with no mechanical timing or general printer plugboard.

## Printer and IBM gang punch

The [June 1946 manual, drawings PX-12-301 to PX-12-305](https://bitsavers.trailing-edge.com/pdf/univOfPennsylvania/eniac/ENIAC_Operating_Manual_Jun46.pdf#page=43) maps 16 groups of five decades. Use the original connections. Group 1 stands in for master programmer decades 14–18 with the current one-based pass. Groups 2–7 take the upper then lower halves of accumulators 13–15. Group 8 takes the low half of 16. Groups 9–16 take both halves of 17–20.

PRINT sets bits 40 and 32, with end in bit 33. Bits 0–15 enable groups 1–16. Bits 16–30 couple a group to its right neighbor. Other bits are zero. Route each group to its corresponding five columns. Use the leftmost sign of a coupled field and punch row 11 over its first digit for minus. Suppress disabled groups after conversion. Keep sources stable. Complement conversion works right to left and propagates the units correction through coupled groups. Magnitudes wrap at the field width.

Each of 80 logical steps emits one column with display bit 87 set, zero-based column in 17–11 and row mask in 10–0. The host captures complete cards. The direction models carry propagation, not punch movement. Fixed sequential column wiring omits arbitrary plugboard permutations, emitter constants and mechanical timing. The separate PUNCH shortcut still records the multiplier pair.
