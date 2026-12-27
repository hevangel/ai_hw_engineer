# PDP-11: regression log truncated by `tee /dev/stderr` — 2026-12-14

## What broke and how it was found

`system/pdp11_am29xx/scripts/run_all.sh` was run with its output sent to a
file (`run_all.sh > work/run_all.log 2>&1`). It ended with exit status 0,
but the log held only 15 lines, from the TC11 test onward. The lines for
lint, the directed tests (FIS included), CQKC and the random sweeps were
gone, and the file held 1,195 NUL bytes. The pass/fail verdict was sound:
the script runs under `set -eu` and every check stops it on a failure. But
the log could not show which checks had run.

## Root cause and why verification missed it

The directed-test checks printed the oracle's verdict with
`... | tail -1 | tee /dev/stderr | grep -q PASS`. On Linux, opening
`/dev/stderr` reopens the file behind file descriptor 2, and tee opens it
with truncation. Each check therefore truncated the log. The shell kept
writing at its old offset, which left a hole of NUL bytes where the earlier
lines had been. `run_tc11.sh` has the same pattern, so the TC11 check
truncated it once more. On a terminal, where every earlier run had been
watched, `/dev/stderr` is the tty and nothing is lost.

## Fix and re-verification

- `run_all.sh` and `run_tc11.sh` use a `pass` shell function instead. It
  reads the verdict line, prints it, and fails unless the line starts with
  PASS.
- A test script checks that `pass` still stops a `set -eu` script on a
  FAIL line.
- The directed-test section of `run_all.sh` and `run_tc11.sh` were rerun
  with output sent to a file: every line is present and there are no NUL
  bytes.
