#!/bin/sh
# TC11 DECtape against SIMH (needs SIMH_PDP11). tests/tc11.s runs a table of
# tape commands on unit 0 (a patterned tape) and unit 1 (a blank one) and
# records the polling count and the registers after each step. The oracle
# compares the trace, the records (so the tape timing too) and both tape
# images after the run.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
# Print the oracle's last line and fail unless it is a PASS. (Not
# "tee /dev/stderr": with stderr redirected to a file, tee reopens and
# truncates it.)
pass() { read -r line; echo "$line"; case "$line" in PASS*) return 0 ;; esac; return 1; }
W=$SYSTEM/work/tc
mkdir -p "$W"
python3 "$SYSTEM/scripts/mkdt.py" pattern "$W/u0.dt"
python3 "$SYSTEM/scripts/mkdt.py" blank "$W/u1.dt"
python3 "$SYSTEM/scripts/oracle.py" "$SYSTEM/tests/tc11.s" --max 4000000 \
    --dt "$W/u0.dt" --dt "$W/u1.dt" --check 10000-27776 | tail -1 | pass
