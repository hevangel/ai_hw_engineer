# PDP-10 KA10: a misdiagnosed SIMH flake and DATAO one count early — 2026-12-14

## What broke and how it was found

Two faults sat in the PDP-10's device timing, and the first report hid
both.

1. **The oracle was not deterministic, and the report blamed the wrong
   cause.** The interrupt-driven CTY test (`tests/pi.s`) failed against SIMH
   now and then by one instruction. The first report put this down to
   SIMH's wall-clock-calibrated clock, made the test idle for 2,000 loop
   passes, and let `run_all.sh` retry it three times. Adding the paper-tape
   reader brought it back in a worse form: the reader's BLKI interrupts
   differed from SIMH in four runs out of four, by an amount that changed
   from run to run. The cause is in SIMH's `sim_process_event`. When an
   event is processed late (SIMH checks its queue only at the top of the
   instruction loop and after an effective-address step, but core
   references also count down), the counts by which it was late are
   dropped, so every event behind it moves later by that amount. The
   KA10's clock and console-poll events are always in the queue and their
   lateness follows the wall clock.
2. **DATAO started its device one count early.** SIMH's DATAO reads its
   word from core, one count, before it calls the device; the RTL counted
   the completion from before the read. The new LP10 test, whose handler
   sends a word per interrupt, took the interrupt one instruction before
   SIMH. The CTY and paper-tape punch had the same fault.

## Root cause and why verification missed it

- The retry loop turned a real disagreement into a pass. "SIMH is flaky"
  was accepted after trials that never looked inside SIMH's event queue.
  The trials showed that the RTL always gave the same result and SIMH did
  not. That was true, but it did not explain why SIMH varied.
- The same flake hid the DATAO fault. The first-event idle and the retries
  absorbed one-instruction differences, and every test that started a unit
  by DATAO polled DONE in a two-instruction loop, which cannot see a
  one-count shift. The PDP-11 note of the same day
  ([2026-12-14-pdp11-device-wait-edge.md](2026-12-14-pdp11-device-wait-edge.md))
  shows the mirror case: there the polled tests could see the shift and the
  interrupt-driven ones could not.

## Fix and re-verification

- `scripts/simh_event_catchup.py` patches `sim_process_event` to carry the
  late counts forward. `scripts/build_simh_oracle.sh` clones SIMH at a
  pinned commit, applies the patch, and builds `pdp10-ka`. With the patch,
  four SIMH runs give identical interrupt steps. The idle loops in
  `pi.s`/`ptape.s` and the retry loop in `run_all.sh` are removed.
- The RTL's device completions happen only at tick words, SIMH's two
  event-check points (spec A11). DATAO starts its unit from the count that
  includes its memory read (A15).
- `pi`, `ptape` (READ IN, BLKI by interrupt, punch) and `lpt` (an interrupt
  per word) pass instruction for instruction. The full `run_all.sh`
  (directed tests, DEC's 21 diagnostics, 200 random programs, synthesis)
  passes against the patched oracle.

## Prevention

- A test that passes only on retry is a failing test. Before a difference
  is put down to the reference, find the line in the reference that causes
  it; until then, record it as an open defect, not as tolerated variation.
- Each device timing rule is now checked both ways: polled and interrupt
  driven, with an interrupt test whose handler starts the next transfer
  itself (`tests/lpt.s`), so a one-count shift moves an interrupt.
- The oracle build is a script with a pinned commit, so "SIMH" in a report
  names one reproducible binary.
