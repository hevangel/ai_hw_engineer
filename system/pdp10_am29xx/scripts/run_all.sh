#!/bin/sh
# Full regression: lint, build, every directed test against SIMH (needs
# SIMH_PDP10), DEC's KA10 diagnostics (scripts/run_diags.sh), the
# random-program sweep, then synthesis.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$SYSTEM/work"
sh "$SYSTEM/scripts/run_lint.sh"
sh "$SYSTEM/scripts/build_sim.sh"
O="python3 $SYSTEM/scripts/oracle.py"
for t in smoke jrst uuo user fp; do
  $O "$SYSTEM/tests/$t.s" | tail -1 | tee /dev/stderr | grep -q PASS
done
# SIMH calibrates its clock from wall time, and a clock event that lands
# near a CTY completion moves the interrupt by an instruction now and then
# (report, issue 9). The RTL is deterministic, so a real fault fails every
# try; up to three tries absorb SIMH's variation.
pi_ok=0
for try in 1 2 3; do
  if $O "$SYSTEM/tests/pi.s" --max 200000 | tail -1 | tee /dev/stderr | grep -q PASS; then
    pi_ok=1; break
  fi
done
[ "$pi_ok" = 1 ]
sh "$SYSTEM/scripts/run_diags.sh"
sh "$SYSTEM/scripts/run_fuzz.sh" 200 400
sh "$SYSTEM/scripts/run_synth.sh"
echo "regression complete"
