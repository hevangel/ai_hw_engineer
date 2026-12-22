#!/bin/sh
# Build and run the self-checking array block test with Verilator.
# Usage: run_sim.sh [seed]
set -eu
cd "$(dirname "$0")/.."
W=work/sim
mkdir -p "$W"
echo "=== Simulation: intel_43205 array blocks ==="
# Without the unroll limit the error-pair loops become 15 Mbytes of C++.
verilator --binary --timing --unroll-count 4 --top-module tb_intel_43205_array -Mdir "$W/obj" \
    src/*.sv tb/tb_intel_43205_array.sv > "$W/build.log" 2>&1 || { cat "$W/build.log"; exit 1; }
"$W/obj/Vtb_intel_43205_array" +SPEC=spec "+verilator+seed+${1:-43205}" > "$W/array.log" 2>&1 \
    || { cat "$W/array.log"; exit 1; }
cat "$W/array.log"
grep -q "TEST PASSED" "$W/array.log"
