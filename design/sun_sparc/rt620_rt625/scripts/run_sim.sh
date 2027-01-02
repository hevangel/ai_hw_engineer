#!/bin/sh
# Verilator lint, build, and 29-scenario differential simulation for TI RT620/RT625
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

echo "=== Verilator lint ==="
verilator --lint-only -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL \
    -I"$DESIGN_DIR/src" \
    "$DESIGN_DIR/src/rt620_rt625_pkg.sv" \
    "$DESIGN_DIR/src/rt620_rt625_regfile.sv" \
    "$DESIGN_DIR/src/rt620_rt625_alu.sv" \
    "$DESIGN_DIR/src/rt620_rt625_muldiv.sv" \
    "$DESIGN_DIR/src/rt620_rt625_core.sv" \
    --top-module rt620_rt625_core

echo "=== Building Verilator simulation binary ==="
verilator --binary --timing -O2 -Wall -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL -Wno-TIMESCALEMOD -Wno-BLKSEQ \
    -I"$DESIGN_DIR/src" \
    --Mdir "$WORK_DIR/obj_dir" \
    -o "$WORK_DIR/sim_rt620_rt625" \
    "$DESIGN_DIR/src/rt620_rt625_pkg.sv" \
    "$DESIGN_DIR/src/rt620_rt625_regfile.sv" \
    "$DESIGN_DIR/src/rt620_rt625_alu.sv" \
    "$DESIGN_DIR/src/rt620_rt625_muldiv.sv" \
    "$DESIGN_DIR/src/rt620_rt625_core.sv" \
    "$DESIGN_DIR/tb/tb_rt620_rt625.sv" \
    --top-module tb_rt620_rt625

echo "=== Running differential suite against SPARC V8 + hyperSPARC oracle ==="
python3 "$DESIGN_DIR/tb/run_diff.py" "$WORK_DIR/sim_rt620_rt625"
