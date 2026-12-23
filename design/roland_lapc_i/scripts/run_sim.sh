#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

SRCS="$DESIGN_DIR/src/roland_mpu401.sv $DESIGN_DIR/src/roland_la32.sv $DESIGN_DIR/src/roland_lapc_i.sv"

echo "=== [roland_lapc_i] Verilator lint ==="
verilator --lint-only -Wall --top-module roland_lapc_i $SRCS

echo "=== [roland_lapc_i] Building Verilator simulation ==="
verilator --cc --exe --build -O2 -Wall --top-module roland_lapc_i -j 4 \
    --Mdir "$WORK_DIR/obj_dir" -o tb_roland_lapc_i \
    $SRCS "$DESIGN_DIR/tb/tb_roland_lapc_i.cpp" > "$WORK_DIR/build.log" 2>&1

echo "=== [roland_lapc_i] Running simulation ==="
"$WORK_DIR/obj_dir/tb_roland_lapc_i"
