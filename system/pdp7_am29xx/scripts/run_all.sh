#!/bin/sh
# Full regression: lint, build, every directed test against SIMH (needs
# SIMH_PDP7), DEC's MAINDEC 701 and CONTEST II diagnostics from their
# paper tapes, the random-program sweep, keyboard/clock, then synthesis.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$SYSTEM/work"
sh "$SYSTEM/scripts/run_lint.sh"
sh "$SYSTEM/scripts/build_sim.sh"
O="python3 $SYSTEM/scripts/oracle.py"
$O "$SYSTEM/tests/smoke.s" | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/jumps.s" | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/extend.s" | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/eae.s" | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/misc.s" --sr 123456 | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/intr.s" | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/tape.s" --tape "$SYSTEM/tests/tape.ptr" | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/drum.s" --drm | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/lpt.s" --lpt | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/dectape.s" --dt --max 5000000 | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/dtunits.s" --dtunits 1035 --dtlock 3 --max 5000000 | tail -1 | tee /dev/stderr | grep -q PASS
sh "$SYSTEM/scripts/run_maindec.sh"
sh "$SYSTEM/scripts/run_fuzz.sh" 40 2000
python3 "$SYSTEM/scripts/test_io.py"
sh "$SYSTEM/scripts/run_synth.sh"
echo "regression complete"
