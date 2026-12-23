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
rc=0
run map src/intel_43204_access_map.sv & m=$!
run regs src/intel_43204_regs.sv & r=$!
wait $m || { echo "FAIL: map"; rc=1; }
wait $r || { echo "FAIL: regs"; rc=1; }
for n in map regs; do echo "--- $n"; cat "$W/$n.log" || true; done
exit $rc
