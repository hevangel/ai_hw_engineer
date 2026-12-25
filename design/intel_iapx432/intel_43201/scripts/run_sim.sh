#!/bin/sh
# Build and run the self-checking tests with Verilator, in parallel.
#   decoder  Instruction fetch and decoder, three seeds
#   gdp      Whole programs on intel_gdp_core, which contains the blocks of both chips: cache
#            sizes 8 and 4 with three seeds, 2 and 1 with one. gdp_core.py is the reference
# Usage: run_sim.sh [first seed]
set -eu
cd "$(dirname "$0")/.."
W=work/sim
SEED=${1:-43201}
mkdir -p "$W"
echo "=== Simulation: intel_43201 ==="
# build <name> <top module> <files and options>. State without a reset starts at random values.
build() {
    n=$1; top=$2; shift 2
    rm -f "$W/$n".*.log
    verilator --binary --timing --x-initial unique -CFLAGS -O1 -j 2 --output-split 8000 --top-module "$top" \
        -Mdir "$W/$n" "$@" src/*.sv > "$W/$n.build.log" 2>&1 || { cat "$W/$n.build.log"; return 1; }
}
# run <name> <top module> <seed> <generator and its arguments>
run() {
    n=$1; top=$2; s=$3; log=$W/$1.$3.log; shift 3
    python3 "$@" > "$log" || { cat "$log"; return 1; }
    "$W/$n/V$top" "+VECTORS=$W/$n.$s.txt" "+verilator+seed+$s" +verilator+rand+reset+2 >> "$log" 2>&1
    grep -q "TEST PASSED" "$log"
}
decoder() {
    build decoder tb_intel_43201_decoder tb/tb_intel_43201_decoder.sv || return 1
    for i in 0 1 2; do
        s=$((SEED + i))
        run decoder tb_intel_43201_decoder $s scripts/gen_decoder_vectors.py "$W/decoder.$s.txt" $s 64 || return 1
    done
}
gdp() {
    n=$1; o=$2; t=$3; seeds=$4
    build "$n" tb_intel_gdp_programs "-GOBJECT_ENTRIES=$o" "-GTABLE_ENTRIES=$t" ../intel_43202/src/*.sv \
        tb/tb_intel_gdp_programs.sv || return 1
    pids=
    for i in $(seq 0 $((seeds - 1))); do
        s=$((SEED + i))
        run "$n" tb_intel_gdp_programs $s scripts/gen_program_vectors.py "$W/$n.$s.txt" $s 40000 "$o" "$t" &
        pids="$pids $!"
    done
    r=0
    for p in $pids; do wait "$p" || r=1; done
    return $r
}
decoder & a=$!
gdp gdp84 8 4 3 & b=$!
gdp gdp21 2 1 1 & c=$!
rc=0
wait $a || { echo "FAIL: decoder"; rc=1; }
wait $b || { echo "FAIL: gdp84"; rc=1; }
wait $c || { echo "FAIL: gdp21"; rc=1; }
for f in "$W"/decoder.*.log "$W"/gdp??.*.log; do
    case $f in *build.log) ;; *) echo "--- $f"; tail -8 "$f" ;; esac
done
exit $rc
