#!/bin/sh
# Every check, one after another; each uses the machine's processors itself.
# Checks that need outside material (DP2200_NETLIST, DP2200_TAPES) are reported
# as skipped when it is absent, and the summary then says so.
set -u
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
failed="" skipped=""
stage() {
    name=$1
    shift
    echo "=== $name"
    "$@"
    rc=$?
    if [ $rc = 77 ]; then skipped="$skipped $name"; elif [ $rc != 0 ]; then failed="$failed $name"; fi
}
stage lint sh "$SYSTEM/scripts/run_lint.sh"
stage simulation sh "$SYSTEM/scripts/run_sim.sh"
stage panel python3 "$SYSTEM/scripts/test_panel.py"
stage formal sh "$SYSTEM/scripts/run_formal.sh"
stage synthesis sh "$SYSTEM/scripts/run_synth.sh"
stage lockstep sh "$SYSTEM/scripts/run_lockstep.sh"
stage software sh "$SYSTEM/scripts/run_software.sh"
stage mutation python3 "$SYSTEM/scripts/run_mutation.py"
[ -n "$skipped" ] && echo "SKIPPED:$skipped"
if [ -n "$failed" ]; then echo "FAILED:$failed"; exit 1; fi
echo "All checks that ran pass"
