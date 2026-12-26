#!/bin/sh
# Lint, build Verilator simulation binary, and run differential verification suite
# (directed SPARC V8 + Tsunami SRMMU + traps + IRQ + Clang-compiled SPARC V8 C workload).
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

echo "=== Verilator lint ==="
verilator --lint-only -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL \
    -I"$DESIGN_DIR/src" \
    "$DESIGN_DIR/src/tms390s10_pkg.sv" \
    "$DESIGN_DIR/src/tms390s10_regfile.sv" \
    "$DESIGN_DIR/src/tms390s10_alu.sv" \
    "$DESIGN_DIR/src/tms390s10_muldiv.sv" \
    "$DESIGN_DIR/src/tms390s10_core.sv" \
    --top-module tms390s10_core

echo "=== Building Verilator simulation binary ==="
verilator --binary --sv -j 0 \
    --top-module tb_tms390s10 \
    -I"$DESIGN_DIR/src" \
    -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL -Wno-TIMESCALEMOD \
    --Mdir "$WORK_DIR/obj_dir" \
    -o "$WORK_DIR/sim_tms390s10" \
    "$DESIGN_DIR/src/tms390s10_pkg.sv" \
    "$DESIGN_DIR/src/tms390s10_regfile.sv" \
    "$DESIGN_DIR/src/tms390s10_alu.sv" \
    "$DESIGN_DIR/src/tms390s10_muldiv.sv" \
    "$DESIGN_DIR/src/tms390s10_core.sv" \
    "$DESIGN_DIR/tb/tb_tms390s10.sv"

echo "=== Running differential suite against SPARC V8 + Tsunami oracle ==="
python3 "$DESIGN_DIR/tb/run_diff.py" "$WORK_DIR/sim_tms390s10"
