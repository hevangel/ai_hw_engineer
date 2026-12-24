#!/bin/sh
# Build and run the self-checking tests with Verilator, in parallel.
# Usage: run_sim.sh [seed]
set -eu
cd "$(dirname "$0")/.."
W=work/sim
SEED=${1:-43205}
mkdir -p "$W"
echo "=== Simulation: intel_43205 ==="

# run <name> <RTL files>: test tb/tb_intel_43205_<name>.sv, or tb_intel_43205.sv for pins
run() {
    n=$1; shift
    t=tb_intel_43205_$n
    [ "$n" = pins ] && t=tb_intel_43205
    rm -f "$W/$n.log"
    # Without the unroll limit the ECC error-pair loops become 15 Mbytes of C++.
    # State without a reset starts at random values.
    verilator --binary --timing --unroll-count 4 --x-initial unique \
        --top-module "$t" -Mdir "$W/$n" "$@" "tb/$t.sv" \
        > "$W/$n.build.log" 2>&1 || { cat "$W/$n.build.log"; return 1; }
    "$W/$n/V$t" +SPEC=spec +SPEC43204=../intel_43204/spec "+verilator+seed+$SEED" +verilator+rand+reset+2 \
        > "$W/$n.log" 2>&1 || return 1
    grep -q "TEST PASSED" "$W/$n.log"
}
rc=0
run array src/intel_43205_ecc.sv src/intel_43205_addr_map.sv src/intel_43205_array_map.sv & a=$!
run regs src/intel_43205_regs.sv & r=$!
run refresh src/intel_43205_refresh.sv src/intel_43205_regs.sv src/intel_43205_ecc.sv & f=$!
run storage src/intel_43205_storage.sv src/intel_43205_array_cmd.sv src/intel_43205_array_map.sv \
    src/intel_43205_refresh.sv src/intel_43205_regs.sv src/intel_43205_ecc.sv & s=$!
run bus src/*.sv & b=$!
run pins src/*.sv & p=$!
wait $a || { echo "FAIL: array"; rc=1; }
wait $r || { echo "FAIL: regs"; rc=1; }
wait $f || { echo "FAIL: refresh"; rc=1; }
wait $s || { echo "FAIL: storage"; rc=1; }
wait $b || { echo "FAIL: bus"; rc=1; }
wait $p || { echo "FAIL: pins"; rc=1; }
# Two modules, two buses and checkers: one build, its parts four at a time.
PARTS="permanent elsewhere storm switch commands checking lines late edge"
rm -f "$W"/recovery.*.log
if verilator --binary --timing --unroll-count 4 --x-initial unique -O3 \
    --top-module tb_intel_43205_recovery -Mdir "$W/recovery" src/*.sv \
    tb/tb_intel_43205_recovery.sv > "$W/recovery.build.log" 2>&1; then
    for n in $PARTS; do echo "$n"; done | xargs -P4 -I{} sh -c "\"$W/recovery/Vtb_intel_43205_recovery\" \
        +PART={} +SPEC43204=../intel_43204/spec +verilator+seed+$SEED +verilator+rand+reset+2 \
        > \"$W/recovery.{}.log\" 2>&1 || true"
else
    cat "$W/recovery.build.log"; rc=1
fi
for n in $PARTS; do
    grep -q "TEST PASSED" "$W/recovery.$n.log" || { echo "FAIL: recovery $n"; rc=1; }
done
for n in array regs refresh storage bus pins; do echo "--- $n"; cat "$W/$n.log"; done
for n in $PARTS; do echo "--- recovery $n"; cat "$W/recovery.$n.log" || true; done
exit $rc
