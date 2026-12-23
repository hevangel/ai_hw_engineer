#!/bin/sh
# Build and run the self-checking tests with Verilator, in parallel.
# Usage: run_sim.sh [seed]
set -eu
cd "$(dirname "$0")/.."
W=work/sim
SEED=${1:-43204}
mkdir -p "$W"
echo "=== Simulation: intel_43204 ==="

# run <name> <RTL files>: test tb/tb_intel_43204_<name>.sv
run() {
    n=$1; shift
    t=tb_intel_43204_$n
    rm -f "$W/$n.log"
    # State without a reset starts at random values.
    verilator --binary --timing --unroll-count 4 --x-initial unique \
        --top-module "$t" -Mdir "$W/$n" "$@" "tb/$t.sv" \
        > "$W/$n.build.log" 2>&1 || { cat "$W/$n.build.log"; return 1; }
    "$W/$n/V$t" +SPEC=spec "+verilator+seed+$SEED" +verilator+rand+reset+2 \
        > "$W/$n.log" 2>&1 || return 1
    grep -q "TEST PASSED" "$W/$n.log"
}
names=
start() { run "$@" & names="$names $1:$!"; }
start map src/intel_43204_access_map.sv
start regs src/intel_43204_regs.sv
start arbiter src/intel_43204_arbiter.sv
start acd src/intel_43204_access_map.sv src/intel_43204_acd.sv
rc=0
for p in $names; do
    wait "${p#*:}" || { echo "FAIL: ${p%%:*}"; rc=1; }
    echo "--- ${p%%:*}"; cat "$W/${p%%:*}.log" || true
done

# The system test: BIUs and 43205s without and with their pads.
joint() {
    n=$1; shift
    t=tb_intel_43204_joint
    rm -f "$W/$n".*.log
    verilator --binary --timing --unroll-count 4 --x-initial unique -CFLAGS -O1 -j 2 \
        --output-split 8000 "$@" --top-module $t -Mdir "$W/$n" src/*.sv \
        ../intel_43205/src/*.sv tb/$t.sv > "$W/$n.build.log" 2>&1 || { cat "$W/$n.build.log"; return 1; }
    for i in 0 1; do
        "$W/$n/V$t" "+verilator+seed+$((SEED + i))" +verilator+rand+reset+2 > "$W/$n.$i.log" 2>&1 &
    done
    wait
    grep -q "TEST PASSED" "$W/$n.0.log" && grep -q "TEST PASSED" "$W/$n.1.log"
}
joint joint & a=$!
joint pads +define+PADS & b=$!
wait $a || { echo "FAIL: joint"; rc=1; }
wait $b || { echo "FAIL: pads"; rc=1; }
for n in joint pads; do for i in 0 1; do echo "--- $n $i"; tail -5 "$W/$n.$i.log" || true; done; done
exit $rc
