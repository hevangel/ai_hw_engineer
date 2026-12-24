#!/bin/sh
# Build and run the self-checking test with Verilator, three seeds in parallel.
# Usage: run_sim.sh [first seed]
set -eu
cd "$(dirname "$0")/.."
W=work/sim
SEED=${1:-43201}
T=tb_intel_43201_decoder
mkdir -p "$W"
echo "=== Simulation: intel_43201 ==="
# State without a reset starts at random values.
verilator --binary --timing --x-initial unique -CFLAGS -O1 -j 4 --top-module $T -Mdir "$W/decoder" \
    src/*.sv tb/$T.sv > "$W/build.log" 2>&1 || { cat "$W/build.log"; exit 1; }
run() {
    rm -f "$W/$1.log"
    python3 scripts/gen_decoder_vectors.py "$W/vectors_$1" "$1" 64 > "$W/$1.log"
    "$W/decoder/V$T" "+VECTORS=$W/vectors_$1" "+verilator+seed+$1" +verilator+rand+reset+2 >> "$W/$1.log" 2>&1
    grep -q "TEST PASSED" "$W/$1.log"
}
pids=
for i in 0 1 2; do s=$((SEED + i)); run $s & pids="$pids $s:$!"; done
rc=0
for p in $pids; do
    wait "${p#*:}" || { echo "FAIL: seed ${p%%:*}"; rc=1; }
    cat "$W/${p%%:*}.log"
done
exit $rc
