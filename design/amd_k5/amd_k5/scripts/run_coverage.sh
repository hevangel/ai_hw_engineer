#!/usr/bin/env bash
# Line and branch coverage of the RTL by the system programs, quiet and with
# snoops, AHOLD, HOLD and BOFF#, and by random programs in lockstep.
# Run scripts/run_sim.sh first: it writes the system programs.
# Points that no test reached are listed in work/coverage/missed.txt.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
[ -d work/system/1 ] || { echo "Run scripts/run_sim.sh first" >&2; exit 2; }
python_packages unicorn keystone
build cover system --coverage-line
build coverlock lockstep --coverage-line
rm -rf work/coverage
mkdir -p work/coverage
# These count line states, which snoops of their code change.
quiet() { case $1 in cache|k5cache) echo -nocode ;; esac; }
file=+verilator+coverage+file+work/coverage
{
    for program in work/system/1/*/; do
        name=$(basename "$program")
        echo "work/sim/cover/Vtb_k5 $program -r 3 -n 1500000 $file/$name.dat"
        echo "work/sim/cover/Vtb_k5 $program -snoop -boff -hold -na -ewbe -r 8 -n 2500000 $(quiet $name) $file/$name-bus.dat"
    done
    for bits in 16 32; do
        for seed in 1 2 3; do
            image=work/coverage/$bits-$seed
            echo "$PYTHON tb/gen_int.py $seed 4000 $bits $image.bin && work/sim/coverlock/Vtb_k5 -n 200000 -r 2 $image.bin $file/int$bits-$seed.dat"
        done
    done
} | xargs -P "$JOBS" -d '\n' -I{} bash -c '({}) > /dev/null || echo "FAIL: {}"'
verilator_coverage --annotate work/coverage/annotated --annotate-min 1 work/coverage/*.dat
verilator_coverage --write work/coverage/all.info.dat work/coverage/*.dat
"$PYTHON" scripts/missed.py work/coverage/all.info.dat > work/coverage/missed.txt
tail -n 1 work/coverage/missed.txt
