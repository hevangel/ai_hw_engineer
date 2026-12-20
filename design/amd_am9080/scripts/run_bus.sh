#!/bin/sh
# Directed, oracle-independent bus-order tests. Optional $1: alternate CPU source (negative control).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
CPU=${1:-$DESIGN_DIR/src/amd_am9080.sv}
WORK_DIR=${BUS_WORK_DIR:-$DESIGN_DIR/work/bus}
mkdir -p "$WORK_DIR"
verilator --lint-only -Wall --timing --top-module tb_bus_order \
    "$DESIGN_DIR/src/amd_am9080_alu.sv" "$CPU" "$DESIGN_DIR/tb/tb_bus_order.sv"
verilator --binary --timing --top-module tb_bus_order -j 4 --Mdir "$WORK_DIR/obj" -o bus_order \
    "$DESIGN_DIR/src/amd_am9080_alu.sv" "$CPU" "$DESIGN_DIR/tb/tb_bus_order.sv" \
    > "$WORK_DIR/build.log" 2>&1 || { tail -20 "$WORK_DIR/build.log"; exit 1; }
"$WORK_DIR/obj/bus_order" > "$WORK_DIR/bus.log" 2>&1 || true
grep -E '^(PASS|FAIL):|^BUS ORDER' "$WORK_DIR/bus.log"
grep -q '^BUS ORDER PASSED' "$WORK_DIR/bus.log"
