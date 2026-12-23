# 2026-12-23 - Datapoint 2200: DECK READY followed the manual, not the drawing

## What broke

Datapoint's TAPTIM 1.5 diagnostic hung after its first rewind, and later
reported wrong delays:

- `dp_cassette` held DECK READY false on the clear leader. The program waits
  for it there before it writes.
- DECK READY became true as soon as the tape stopped. It should stay false for
  another 101 ms. After a deck select it did not drop at all.

## Why our tests missed it

The device tests and the RTL came from the same reading of the manual. Both the
programmer's and the reference manual say DECK READY is false on the leader. The
tests asserted that sentence, so they passed. The delays were taken from a
rounded total in the manual instead of the one-shots on the drawings, and no
test measured them.

## Fix

The status gate and the one-shot values now follow the demodulator (03-1-01-0032)
and modulator (03-1-01-0042) drawings. The retriggerable one-shot Z1 is fired by
the end of motion as well as by a deck select. TAPTIM now measures all seven
delays within its own tolerances. The device test was changed to match the
drawing, and the conflict with the manual is entry 3 of the assumption ledger.

## Prevention

- `scripts/run_software.sh` runs TAPTIM and compares every measured delay.
- When a manual and a drawing disagree, record it in the ledger and let original
  software decide, before writing the test.
