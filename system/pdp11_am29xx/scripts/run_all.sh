#!/bin/sh
# Full regression: lint, build, directed tests against SIMH (needs
# SIMH_PDP11), the KE11-A unit test against its reference model, the LP11
# line printer, the device tests, DEC's MAINDEC-CQKC instruction exerciser;
# the 11/40 build against SIMH's 11/40 (KT11-D memory management, the 11/40
# instructions, the KE11-E EIS, the KE11-F FIS, CQKC) and its 11/45 (the
# KJ11-A stack limit register); the paper-tape tests (DEC Absolute Loader
# loading CQKC, a tape copy); the random-program sweeps (11/20, 11/40, EIS,
# FIS); the TC11 DECtape test; First Edition UNIX (boot lockstep, a C
# session, a terminal on a DC11 line, DECtape); then synthesis.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
# Print the oracle's last line and fail unless it is a PASS. (Not
# "tee /dev/stderr": with stderr redirected to a file, tee reopens and
# truncates it.)
pass() { read -r line; echo "$line"; case "$line" in PASS*) return 0 ;; esac; return 1; }
mkdir -p "$SYSTEM/work/t"
sh "$SYSTEM/scripts/run_lint.sh"
sh "$SYSTEM/scripts/build_sim.sh"
O="python3 $SYSTEM/scripts/oracle.py"
for t in traps ttyint ttwait rsv; do
  $O "$SYSTEM/tests/$t.s" | tail -1 | pass
done
$O "$SYSTEM/tests/ke11.s" --check 20000-21776 | tail -1 | pass
sh "$SYSTEM/scripts/run_ke11_unit.sh" 2000000
$O "$SYSTEM/tests/kt11.s" --kt11 --check 30000-30776 | tail -1 | pass
$O "$SYSTEM/tests/m40.s" --kt11 --check 4000-5176 | tail -1 | pass
$O "$SYSTEM/tests/kj11.s" --kj11 --check 0-176 --check 4000-4176 --check 10000-10776 | tail -1 | pass
$O "$SYSTEM/tests/eis.s" --eis --check 40000-42470 | tail -1 | pass
$O "$SYSTEM/tests/fis.s" --fis --check 40000-64462 | tail -1 | pass
$O "$SYSTEM/tests/lp11.s" --lpt --check 4000-4176 | tail -1 | pass
sh "$SYSTEM/scripts/run_devices.sh"
sh "$SYSTEM/scripts/run_cqkc.sh"
sh "$SYSTEM/scripts/run_cqkc.sh" 30000000 40
sh "$SYSTEM/scripts/run_cqkc.sh" 30000000 40kj
sh "$SYSTEM/scripts/run_cqkc.sh" 30000000 40eis
sh "$SYSTEM/scripts/run_ptload.sh"
sh "$SYSTEM/scripts/run_fuzz.sh" 200 300
sh "$SYSTEM/scripts/run_fuzz.sh" 200 300 m40
sh "$SYSTEM/scripts/run_fuzz.sh" 200 300 eis
sh "$SYSTEM/scripts/run_fuzz.sh" 200 300 fis
sh "$SYSTEM/scripts/run_tc11.sh"
sh "$SYSTEM/scripts/run_unix.sh"
sh "$SYSTEM/scripts/run_synth.sh"
echo "regression complete"
