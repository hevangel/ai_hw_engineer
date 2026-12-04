#!/bin/sh
# Build the persistent IBM System/360 Model 30 Verilator RTL simulator with FST tracing.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$SYSTEM/../../design/ibm_system360/src"
mkdir -p "$SYSTEM/work/obj"

echo "=== Building persistent Vibm_s360_model30 simulator (Verilator + FST) ==="
verilator --cc --exe --build -j 4 -I"$S360" --trace-fst --trace-depth 2 \
    --top-module ibm_s360_model30 --Mdir "$SYSTEM/work/obj" \
    "$S360/ibm_s360_alu.sv" \
    "$S360/ibm_s360_addr.sv" \
    "$S360/ibm_s360_psw.sv" \
    "$S360/ibm_s360_fpu.sv" \
    "$S360/ibm_s360_channel.sv" \
    "$S360/ibm_s360_cpu.sv" \
    "$S360/periph/ibm_s360_dev_mux.sv" \
    "$S360/periph/ibm_s360_1052.sv" \
    "$S360/periph/ibm_s360_2540.sv" \
    "$S360/periph/ibm_s360_1403.sv" \
    "$S360/periph/ibm_s360_2311.sv" \
    "$S360/periph/ibm_s360_2400.sv" \
    "$SYSTEM/src/ibm_s360_model30.sv" \
    "$SYSTEM/host/simulator.cpp" \
    > "$SYSTEM/work/build_host.log" 2>&1

echo "Built $SYSTEM/work/obj/Vibm_s360_model30"
