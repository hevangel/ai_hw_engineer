#!/bin/sh
# Build and run the self-checking tests with Verilator, in parallel.
#   bus     Bus master of the 43202 and bus monitor of the 43201 with a slave model
#   alu     Arithmetic unit, every operator with corner values and random ones
#   fpu     Floating-point unit, every operator and type, mode, class of operand and fault
#   address Address unit, with cache sizes 8 and 4, 3 and 2, and 1 and 1. The operations, their
#           results and accesses come from the reference model gdp_address.py
#   path    The same through the bus master, with a slave on its pins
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
# address <name> <object entries> <table entries> <seeds> <options>
address() {
    n=$1; o=$2; t=$3; seeds=$4; shift 4
    top=tb_intel_43202_address
    rm -f "$W/$n".*.log
    verilator --binary --timing --x-initial unique -CFLAGS -O1 -j 2 --top-module $top -Mdir "$W/$n" \
        "-GOBJECT_ENTRIES=$o" "-GTABLE_ENTRIES=$t" "$@" src/*.sv tb/$top.sv > "$W/$n.build.log" 2>&1 \
        || { cat "$W/$n.build.log"; return 1; }
    for i in $(seq 0 $((seeds - 1))); do
        s=$((SEED + i))
        python3 scripts/gen_address_vectors.py "$W/$n.$i.txt" $s 100000 "$o" "$t" > "$W/$n.$i.log" || return 1
        "$W/$n/V$top" "+VECTORS=$W/$n.$i.txt" "+verilator+seed+$s" +verilator+rand+reset+2 >> "$W/$n.$i.log" 2>&1
        grep -q "TEST PASSED" "$W/$n.$i.log" || return 1
    done
}
# arithmetic <alu or fpu> <cases of each seed>
arithmetic() {
    n=$1; top=tb_intel_43202_$1
    rm -f "$W/$n".*.log
    verilator --binary --timing --x-initial unique -CFLAGS -O1 -j 2 --top-module "$top" -Mdir "$W/$n" \
        "src/intel_43202_$n.sv" "tb/$top.sv" > "$W/$n.build.log" 2>&1 || { cat "$W/$n.build.log"; return 1; }
    for i in 0 1 2; do
        s=$((SEED + i))
        python3 "scripts/gen_${n}_vectors.py" "$W/$n.$i.txt" $s "$2" > "$W/$n.$i.log" || { cat "$W/$n.$i.log"; return 1; }
        "$W/$n/V$top" "+VECTORS=$W/$n.$i.txt" "+verilator+seed+$s" +verilator+rand+reset+2 >> "$W/$n.$i.log" 2>&1
        grep -q "TEST PASSED" "$W/$n.$i.log" || return 1
    done
}
# shellcheck disable=SC2086
{
test_ bus 3 tb_intel_43202_bus $BLOCKS tb/tb_intel_43202_bus.sv & a=$!
test_ system 2 tb_intel_43204_joint +define+GDP_BUS +define+PADS $BLOCKS ../intel_43204/src/*.sv \
    ../intel_43205/src/*.sv ../intel_43204/tb/tb_intel_43204_joint.sv & b=$!
address address84 8 4 3 & c=$!
address address32 3 2 1 & d=$!
address address11 1 1 2 & e=$!
address path 8 4 1 +define+WITH_BUS & g=$!
arithmetic alu 150000 & h=$!
arithmetic fpu 100000 & k=$!
}
rc=0
wait $a || { echo "FAIL: bus"; rc=1; }
wait $b || { echo "FAIL: system"; rc=1; }
wait $h || { echo "FAIL: alu"; rc=1; }
wait $k || { echo "FAIL: fpu"; rc=1; }
for p in $c $d $e $g; do wait "$p" || { echo "FAIL: address"; rc=1; }; done
for f in "$W"/bus.?.log "$W"/alu.?.log "$W"/fpu.?.log "$W"/system.?.log "$W"/address??.?.log "$W"/path.?.log; do echo "--- $f"; tail -6 "$f"; done
exit $rc
