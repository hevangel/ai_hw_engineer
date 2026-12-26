#!/bin/sh
# All checks for the 43202. The parts are independent and run in parallel.
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
pids=""
start() { name=$1; shift; "$@" > "work/all_$name.log" 2>&1 & pids="$pids $name:$!"; }
for s in tables lint sim formal synth; do start $s "scripts/run_$s.sh"; done
rc=0
for p in $pids; do
    n=${p%%:*}
    if wait "${p#*:}"; then echo "PASS: $n"; else echo "FAIL: $n"; rc=1; tail -40 "work/all_$n.log"; fi
done
exit $rc
