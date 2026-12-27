#!/bin/sh
# Full regression: lint, build, every directed test against SIMH (needs
# SIMH_PDP7), DEC's MAINDEC 701 and CONTEST II diagnostics from their
# paper tapes, the Type 340 display (needs SIMH_PDP7_DPY), the
# random-program sweep, keyboard/clock, then synthesis.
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
# Type 340 display against SIMH's PDP-7 with a logging display
# (system/_shared/simh_display/build.sh); skipped without SIMH_PDP7_DPY.
if [ -n "${SIMH_PDP7_DPY:-}" ]; then
  python3 "$SYSTEM/scripts/test_dpy.py" | tail -1 | tee /dev/stderr | grep -q PASS
  for s in 1 2 3 4 5 6 7 8; do
    python3 "$SYSTEM/scripts/test_dpy.py" --fuzz $s --lists 40 | tail -1 | tee /dev/stderr | grep -q PASS
  done
fi
sh "$SYSTEM/scripts/run_maindec.sh"
sh "$SYSTEM/scripts/run_fuzz.sh" 40 2000
python3 "$SYSTEM/scripts/test_io.py"
python3 "$SYSTEM/scripts/test_panel.py"
sh "$SYSTEM/scripts/run_synth.sh"
echo "regression complete"
