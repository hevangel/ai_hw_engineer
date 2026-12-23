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
rc=0
for p in $names; do
    wait "${p#*:}" || { echo "FAIL: ${p%%:*}"; rc=1; }
    echo "--- ${p%%:*}"; cat "$W/${p%%:*}.log" || true
done
exit $rc
