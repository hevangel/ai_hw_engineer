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
| 24–20 | Source 1–22 |
| 25 | S output when set, A otherwise |
| 32–26 | Transmission count, 1–99 |
| 33 | End of chain, repeat from stage zero or stop |

Synchronous reset clears the sequencer. The host clears and deposits the patch. Invalid digits, out-of-range controls, empty fan-out, self-connections and unterminated chains fault. This restricted stepper omits parallel independent chains, multiplier, divider, function tables, card transport and pulse timing.
