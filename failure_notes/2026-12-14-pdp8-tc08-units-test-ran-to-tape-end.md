# 2026-12-14 - PDP-8 TC08: units test passed while its last read never ran

## What broke

`system/pdp8_am29xx/scripts/test_dt8_units.py`, committed in "TC08 units
0-7, off reel and write lock", reported PASS on memory, tape images and the
unit 1 detach. Its final step was supposed to read block 2 of unit 2 and store
status B in `sb4`. It never did. Unit 2 searched forward to the end of the
tape and the program stopped at the error HLT inside its WAIT routine. `sb4`
read 0000 only because nothing had written it.

Found when a CAF step appended to the test came out with block numbers of
0000. Breaking on the FIND routine in SIMH showed the unit 2 search reporting
blocks 3, 4, 5 ... 762 without ever matching 2.

## Root cause

A TU56 starting from rest passes about 1,250 lines (2.2 blocks) while it
accelerates (SIMH ACCTIME), so the first block a search from the leader sees
is block 3. `find(2)` therefore could not succeed. The search ran on for about
10 million instructions until the end zone set ERF.

Why the checks passed:

- The test compared the RTL with SIMH, and both behaved identically. The
  comparison proves agreement, not that the scenario happened.
- The run check only asked for "stopped", not "stopped at the program's last
  HLT", so the error HLT counted as success.
- The poll log at 0600 overflowed through the 1000 buffer. The test counted
  only 0600-0777, which reported a plausible 128 waits.

## Fix and re-verification

- The unit 2 read now targets block 5.
- The test requires both the RTL and SIMH to halt at the `END` label.
- The poll log moved to 4000-5377 and the routines to 5400, so neither can
  overrun code or buffers.
- The test now runs 1.39 million instructions instead of 11.4 million.
- Result: `sb4` = 0001 (DTF, no error); memory, three tape images and the
  detach all match SIMH.
- The added CAF step was checked to discriminate: with the CAF replaced by a
  NOP, SIMH stops at the WAIT error HLT with non-zero status.

## Same audit, other systems

The PDP-7 and PDP-1 device tests were checked the same way:

- **PDP-7 drum, line printer and DECtape:** all three already stopped at their
  final HLT. They now label it `end,`, and `oracle.py` fails a run that halts
  anywhere else. A copy with the label on the drum test's error HLT was
  checked to fail.
- **PDP-1 `test_drp.py` and `test_drum.py`:** with SIMH present they checked
  agreement only. The expected-transfer check ran only without SIMH, and for
  the parallel drum it had never passed. The program's `jsp fill` replaces AC
  with the return address, so the fill started from 0206, not 0123. Both
  simulators did the same, so the SIMH comparison passed. The program now
  sets the first value in `val`, and both tests apply the expected-transfer
  check in either mode.

## Prevention

A differential test that checks only "same result as the oracle" must also
check that the program finished where intended: the halt address, plus a
marker the scenario's last step writes. In `system/` device tests the run
check now names the final HLT label. A test that halts anywhere else fails,
even when both simulators agree.
