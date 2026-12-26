#!/bin/sh
# Build and run Verilator simulation + differential oracle checks for MB86900
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

echo "=== Verilator lint ==="
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-BLKSEQ \
    -I"$DESIGN_DIR/src" \
    "$DESIGN_DIR/src/mb86900_pkg.sv" \
    "$DESIGN_DIR/src/mb86900_alu.sv" \
    "$DESIGN_DIR/src/mb86900_core.sv"

echo "=== Building Verilator simulation binary ==="
verilator --binary --sv -j 0 \
    --top-module tb_mb86900 \
    -I"$DESIGN_DIR/src" \
    -Wno-WIDTH -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-BLKSEQ -Wno-TIMESCALEMOD \
    --Mdir "$WORK_DIR/obj_dir" \
    -o "$WORK_DIR/sim_mb86900" \
    "$DESIGN_DIR/src/mb86900_pkg.sv" \
    "$DESIGN_DIR/src/mb86900_alu.sv" \
    "$DESIGN_DIR/src/mb86900_core.sv" \
    "$DESIGN_DIR/tb/tb_mb86900.sv"

echo "=== Running differential suite against SPARC V7 oracle ==="
python3 "$DESIGN_DIR/tb/run_diff.py" "$WORK_DIR/sim_mb86900"
