#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$SYSTEM/../../design/ibm_system360/src"
mkdir -p "$SYSTEM/work/obj"
echo "=== Building persistent Vibm_s360_model20 simulator (Verilator + FST) ==="
verilator --cc --exe --build -j 4 --trace-fst --trace-depth 2 \
    --top-module ibm_s360_model20 --Mdir "$SYSTEM/work/obj" \
    "$S360/ibm_s360_m20_cpu.sv" \
    "$SYSTEM/src/ibm_s360_model20.sv" \
    "$SYSTEM/host/simulator.cpp" \
    > "$SYSTEM/work/build_host.log" 2>&1
echo "Built $SYSTEM/work/obj/Vibm_s360_model20"
