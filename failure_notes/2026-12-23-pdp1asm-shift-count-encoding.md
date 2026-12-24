# 2026-12-23: PDP-1 assembler encoded shift counts wrongly

## What broke

`system/pdp1_am29xx/scripts/pdp1asm.py` converted a shift operand `n` to the
instruction field `popcount(n)`. The machine shifts once for each 1 bit in
IR<8:0>, so the field must hold `n` ones. `ral 3` became field 2 (one step)
and `ril 6` field 2 (one step). The fuzz generator's counts 1-9 were
affected the same way.

It was found by the new paper-tape round-trip test (`test_ptr.py`). Its
punch routine rotates IO six places between `ppb` frames. The RTL and SIMH
agreed on the punched frames, but those frames did not match the frames
predicted from the input tape, because only two places were rotated.

## Why verification did not catch it

Every shift test compares the RTL with SIMH using the same assembled image.
Both machines ran the mis-encoded instruction identically, so the
comparison passed. `tests/shift.pdp1` says it covers "multi-step counts",
but nothing checked the encoded field against the intended count, so it
only ever ran one- and two-step shifts. The RTL's shifter was right.

## Fix and re-verification

`pdp1asm.py` now emits `(1 << n) - 1` for a count of `n` (1-9). The PDP-1
`run_all.sh` passes with the corrected images, including the SIMH-compared
directed programs, the fuzz and `test_ptr.py`, which now matches both the
predicted frames and SIMH.

## Prevention

A differential test needs an expectation that does not come from the
shared input. `test_ptr.py` checks the punch against frames computed from
the tape as well as against SIMH. Directed tests whose comment promises a
case (here multi-step shifts) should check the listing or the result for
that case. They should not rely on the oracle to agree.
