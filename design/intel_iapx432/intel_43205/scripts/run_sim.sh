#!/bin/sh
# Build and run the self-checking tests with Verilator, in parallel.
# Usage: run_sim.sh [seed]
set -eu
cd "$(dirname "$0")/.."
W=work/sim
SEED=${1:-43205}
mkdir -p "$W"
echo "=== Simulation: intel_43205 ==="

# run <name> <RTL files>: test tb/tb_intel_43205_<name>.sv
run() {
    n=$1; shift
    # Without the unroll limit the ECC error-pair loops become 15 Mbytes of C++.
    # State without a reset starts at random values.
    verilator --binary --timing --unroll-count 4 --x-initial unique \
        --top-module "tb_intel_43205_$n" -Mdir "$W/$n" "$@" "tb/tb_intel_43205_$n.sv" \
        > "$W/$n.build.log" 2>&1 || { cat "$W/$n.build.log"; return 1; }
    "$W/$n/Vtb_intel_43205_$n" +SPEC=spec +SPEC43204=../intel_43204/spec "+verilator+seed+$SEED" +verilator+rand+reset+2 \
        > "$W/$n.log" 2>&1 || return 1
    grep -q "TEST PASSED" "$W/$n.log"
}
run array src/intel_43205_ecc.sv src/intel_43205_addr_map.sv src/intel_43205_array_map.sv & a=$!
run regs src/intel_43205_regs.sv & r=$!
run refresh src/intel_43205_refresh.sv src/intel_43205_regs.sv src/intel_43205_ecc.sv & f=$!
run storage src/intel_43205_storage.sv src/intel_43205_array_cmd.sv src/intel_43205_array_map.sv \
    src/intel_43205_refresh.sv src/intel_43205_regs.sv src/intel_43205_ecc.sv & s=$!
run bus src/*.sv & b=$!
rc=0
wait $a || { echo "FAIL: array"; rc=1; }
wait $r || { echo "FAIL: regs"; rc=1; }
wait $f || { echo "FAIL: refresh"; rc=1; }
wait $s || { echo "FAIL: storage"; rc=1; }
wait $b || { echo "FAIL: bus"; rc=1; }
for n in array regs refresh storage bus; do echo "--- $n"; cat "$W/$n.log"; done
exit $rc
