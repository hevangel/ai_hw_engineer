#!/usr/bin/env bash
# Many seeds of the random tests, from the design folder: FIRST and LAST seed, COUNT programs.
# usage: tb/debug/seeds.sh FIRST LAST COUNT [part ...]    parts: x87 real levels tasks stream vector smc fpu
# Needs the simulators that scripts/run_sim.sh leaves in work/. fpu runs 1000 instructions for each program.
set -eu
first=$1 last=$2 count=$3; shift 3
[ $# -gt 0 ] || set -- x87 real levels tasks stream vector smc fpu
. scripts/common.sh
python_packages
export PYTHON count
for s in $(seq "$first" "$last"); do for p in "$@"; do echo "$p $s"; done; done | xargs -P "$JOBS" -L1 bash -c '
case $0 in
    fpu) run=(work/fpu/Vtb_fpu "$1" "$((count * 1000))");;
    stream|vector|smc) run=("$PYTHON" tb/test_core.py work/core/Vtb_core "$1" "$count" "$0");;
    *) run=("$PYTHON" "tb/test_$0.py" work/core/Vtb_core "$1" "$count");;
esac
r=0; out=$("${run[@]}" 2>&1) || r=$?
[ $r = 0 ] || printf "%s\n" "$out" | grep -v "events:" | cut -c1-260 | head -n 20
echo "== $0 $1 rc=$r $(printf "%s\n" "$out" | grep " wrong$" | cut -c1-170)"
exit $((r != 0))'
