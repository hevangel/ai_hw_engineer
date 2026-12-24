# 2026-12-24: PDP-1 `dzm` stored an unwritten slice register; three undefined shifts ran

## What broke

Two defects in the Am29xx PDP-1 microcode, both found by the first formal
proof of whole instructions (`system/pdp1_am29xx/scripts/run_formal.py`):

1. `dzm` stores slice RAM word 4 (`ZERO`), a constant that nothing ever
   wrote. Real Am2901 RAM powers up with arbitrary contents, so on hardware
   `dzm` would store garbage.
2. Shifts with the undefined subcodes 04, 10 and 14 must halt as illegal.
   They ran as the next subcode (05, 11, 15) and continued.

## Root cause

1. The register map called the word "constant, never written". Reset
   initialised AC and IO only.
2. The control store had no word at those three handler addresses. A blank
   word means "continue", so the sequencer fell into the next handler.

## Why verification did not catch it

- The simulator starts the slice RAM at zero, so the missing write was
  invisible, and SIMH comparison could not show it.
- `test_illegal.py`, written the same day for the unused opcodes, did not
  look at the other place where the spec promises an illegal halt.
- The formal properties had been written into the spec and never run.

## Fix and re-verification

- Reset microcode writes `ZERO`. The three subcode addresses jump to
  `ILLEGAL`.
- With the slice RAM started at a non-zero pattern, 13 of 60 fuzz programs
  matched SIMH before the fix and 60 of 60 after it.
- The PDP-7, PDP-8, PDP-10 and PDP-11 passed a sample of their directed and
  fuzz tests with the same non-zero pattern.
- `test_illegal.py` covers the subcodes (28 cases). The proof runs in
  `run_all.sh`, and putting the first defect back is one of its mutants.

## Prevention

- A register described as constant needs a named place that writes it.
- Run each Am2901 system once with non-zero initial slice RAM.
- Blank control-store words must not be reachable from a dispatch.
