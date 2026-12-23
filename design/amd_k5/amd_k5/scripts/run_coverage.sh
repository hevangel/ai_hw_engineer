#!/usr/bin/env bash
# Line coverage of the RTL by the system programs and the pin tests.
# Run scripts/run_sim.sh first: it writes the programs.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
[ -d work/system/1 ] || { echo "Run scripts/run_sim.sh first" >&2; exit 2; }
build cover system --coverage-line
rm -rf work/coverage
mkdir -p work/coverage
for program in work/system/1/*/; do
    echo "work/sim/cover/Vtb_k5 $program -r 3 -n 900000 +verilator+coverage+file+work/coverage/$(basename "$program").dat"
done | xargs -P "$JOBS" -d '\n' -I{} bash -c '{} > /dev/null'
verilator_coverage --annotate work/coverage/annotated --annotate-min 1 work/coverage/*.dat
