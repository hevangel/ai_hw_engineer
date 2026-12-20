# PDP-7: IORS did not report clock enable — 2026-12-12

## What broke and how it was found

`system/pdp7_am29xx` had been reported complete. Its directed tests and 40
random programs were identical to SIMH's PDP-7, and the clock was tested
functionally. No real PDP-7 software had been run. Running DEC's CONTEST
II exerciser (DIGITAL-4-15A-M, from its bitsavers paper tape, read through
the RIM loader) with switches 1, 2, 16 and 17 up halted at 17246. CONTEST
II's writeup lists 7246 (17246 in the 8K version) as "clon in 7242 did not
turn on enable flag".

The code there is `CLON; IORS; AND (002000); SNA; HLT`. IORS returned
000002 (only the absent-printer bit). The PDP-7 Users Handbook (F-75,
June 1965, Figure 16, "I/ORS Instruction Status Bit Assignments") gives bit
6 as the clock overflow flag and bit 7 (002000) as clock enable.

SIMH halts at the same place, after the same 25,066,899 instructions.

## Root cause and why verification missed it

The RTL's IORS word was copied from SIMH's devices. SIMH's
`pdp18b_defs.h` defines `IOS_CLKON 0002000` but no device ever reports it:
`clk_iors` returns only the overflow flag. The RTL inherited the omission.
The only oracle was SIMH, so the comparison agreed with it. The one
directed test that reads IORS (`tests/intr.s`) runs with the clock off. The
clock test (`tests/clock.s`) checks location 7 and the overflow interrupt,
not IORS.

The shared misreading was "SIMH's status word is the PDP-7 status word".
The spec ledger covered the IORS printer bit (A5) because SIMH's behaviour
there was visible. A bit that SIMH silently never sets left no trace to
copy or to question.

## Fix and re-verification

- `src/pdp7_io.sv`: IORS bit 7 is `clk_on_q` (spec assumption A7).
- CONTEST II now passes its clock-interrupt test on the RTL (60 Hz host
  ticks) and reaches its FINAL STOP at 17726 after 33,463,881 instructions.
- MAINDEC 701 instruction test: the RIM load and one full series are
  identical to SIMH (753,914 and 17,829,932 instructions), ending at the
  normal halt at 2623.
- CONTEST II's first 25,000,000 instructions (load, instruction tests and
  checkerboard) are identical to SIMH.
- `scripts/run_all.sh` passes.

## Prevention

- `scripts/run_maindec.sh` runs both DEC tapes in `scripts/run_all.sh`,
  as AGENTS.md requires real historical software in each processor's
  regression.
- Lesson, recorded in the PDP-7 test plan: check status and flag words
  against the original handbook's bit table, not only against the
  emulator. An emulator may define a bit it never sets, and lockstep
  comparison cannot see that.
- Mutation check in the report: with SAD's XOR changed to OR, MAINDEC 701
  halts at 765 in its SAD test, so the diagnostic is known to see microcode
  faults on this RTL.
