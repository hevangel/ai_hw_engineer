#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

echo "=== [yamaha_ym3812] Verilator lint ==="
verilator --lint-only -Wall --top-module yamaha_ym3812 \
    "$DESIGN_DIR/src/ym3812_tables_pkg.sv" \
    "$DESIGN_DIR/src/ym3812_dac_enc.sv" \
    "$DESIGN_DIR/src/yamaha_ym3812.sv"

echo "=== [yamaha_ym3812] Generating independent oracle vectors ==="
python3 "$SCRIPT_DIR/ym3812_oracle.py" "$WORK_DIR/oracle_vectors.txt" 2200

echo "=== [yamaha_ym3812] Building Verilator simulation ==="
verilator --cc --exe --build -O2 -Wall --top-module yamaha_ym3812 -j 4 \
    --Mdir "$WORK_DIR/obj_dir" -o tb_ym3812 \
    "$DESIGN_DIR/src/ym3812_tables_pkg.sv" \
    "$DESIGN_DIR/src/ym3812_dac_enc.sv" \
    "$DESIGN_DIR/src/yamaha_ym3812.sv" \
    "$DESIGN_DIR/tb/tb_ym3812.cpp" > "$WORK_DIR/build.log" 2>&1

echo "=== [yamaha_ym3812] Running simulation ==="
"$WORK_DIR/obj_dir/tb_ym3812" "$WORK_DIR/oracle_vectors.txt"
