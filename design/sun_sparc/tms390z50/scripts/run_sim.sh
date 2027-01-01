#!/bin/sh
# Verilator lint, build, and 29-scenario differential simulation for TI TMS390Z50
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

echo "=== Verilator lint ==="
verilator --lint-only -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL \
    -I"$DESIGN_DIR/src" \
    "$DESIGN_DIR/src/tms390z50_pkg.sv" \
    "$DESIGN_DIR/src/tms390z50_regfile.sv" \
    "$DESIGN_DIR/src/tms390z50_alu.sv" \
    "$DESIGN_DIR/src/tms390z50_muldiv.sv" \
    "$DESIGN_DIR/src/tms390z50_core.sv" \
    --top-module tms390z50_core

echo "=== Building Verilator simulation binary ==="
verilator --binary --timing -O2 -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL -Wno-TIMESCALEMOD -Wno-BLKSEQ \
    -I"$DESIGN_DIR/src" \
    --Mdir "$WORK_DIR/obj_dir" \
    -o "$WORK_DIR/sim_tms390z50" \
    "$DESIGN_DIR/src/tms390z50_pkg.sv" \
    "$DESIGN_DIR/src/tms390z50_regfile.sv" \
    "$DESIGN_DIR/src/tms390z50_alu.sv" \
    "$DESIGN_DIR/src/tms390z50_muldiv.sv" \
    "$DESIGN_DIR/src/tms390z50_core.sv" \
    "$DESIGN_DIR/tb/tb_tms390z50.sv" \
    --top-module tb_tms390z50

echo "=== Running differential suite against SPARC V8 + Viking oracle ==="
python3 "$DESIGN_DIR/tb/run_diff.py" "$WORK_DIR/sim_tms390z50"
