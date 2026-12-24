#!/bin/sh
# Build and run the self-checking tests with Verilator, in parallel.
#   bus     Bus master of the 43202 and bus monitor of the 43201 with a slave model
#   system  The same blocks as three processors in the joint test of the 43204, with real
#           43204s and 43205s and their pads
# Usage: run_sim.sh [first seed]
set -eu
cd "$(dirname "$0")/.."
W=work/sim
SEED=${1:-43202}
BLOCKS="src/intel_43202_bus.sv ../intel_43201/src/intel_43201_monitor.sv"
mkdir -p "$W"
echo "=== Simulation: intel_43202 ==="

# test <name> <seeds> <top module> <files and options>
test_() {
    n=$1; seeds=$2; t=$3; shift 3
    rm -f "$W/$n".*.log
    # State without a reset starts at random values.
    verilator --binary --timing --unroll-count 4 --x-initial unique -CFLAGS -O1 -j 4 \
        --output-split 8000 --top-module "$t" -Mdir "$W/$n" "$@" > "$W/$n.build.log" 2>&1 \
        || { cat "$W/$n.build.log"; return 1; }
    pids=
    for i in $(seq 0 $((seeds - 1))); do
        "$W/$n/V$t" "+verilator+seed+$((SEED + i))" +verilator+rand+reset+2 > "$W/$n.$i.log" 2>&1 &
        pids="$pids $!"
    done
    r=0
    for p in $pids; do wait "$p" || r=1; done
    for i in $(seq 0 $((seeds - 1))); do grep -q "TEST PASSED" "$W/$n.$i.log" || r=1; done
    return $r
}
# shellcheck disable=SC2086
{
test_ bus 3 tb_intel_43202_bus $BLOCKS tb/tb_intel_43202_bus.sv & a=$!
test_ system 2 tb_intel_43204_joint +define+GDP_BUS +define+PADS $BLOCKS ../intel_43204/src/*.sv \
    ../intel_43205/src/*.sv ../intel_43204/tb/tb_intel_43204_joint.sv & b=$!
}
rc=0
wait $a || { echo "FAIL: bus"; rc=1; }
wait $b || { echo "FAIL: system"; rc=1; }
for f in "$W"/bus.?.log "$W"/system.?.log; do echo "--- $f"; tail -6 "$f"; done
exit $rc
