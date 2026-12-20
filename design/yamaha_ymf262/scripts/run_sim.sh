#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
YM2_DIR="$DESIGN_DIR/../yamaha_ym3812"
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

echo "=== [yamaha_ymf262] Verilator lint ==="
verilator --lint-only -Wall --top-module yamaha_ymf262 \
    "$YM2_DIR/src/ym3812_tables_pkg.sv" \
    "$YM2_DIR/src/ym3812_dac_enc.sv" \
    "$DESIGN_DIR/src/yamaha_ymf262.sv"

echo "=== [yamaha_ymf262] Generating independent OPL3 oracle vectors ==="
python3 "$SCRIPT_DIR/ymf262_oracle.py" "$WORK_DIR/oracle_vectors.txt" 1500

echo "=== [yamaha_ymf262] Building Verilator simulation ==="
verilator --cc --exe --build -O2 -Wall --top-module yamaha_ymf262 -j 4 \
    --Mdir "$WORK_DIR/obj_dir" -o tb_ymf262 \
    "$YM2_DIR/src/ym3812_tables_pkg.sv" \
    "$YM2_DIR/src/ym3812_dac_enc.sv" \
    "$DESIGN_DIR/src/yamaha_ymf262.sv" \
    "$DESIGN_DIR/tb/tb_ymf262.cpp" > "$WORK_DIR/build.log" 2>&1

echo "=== [yamaha_ymf262] Running simulation ==="
"$WORK_DIR/obj_dir/tb_ymf262" "$WORK_DIR/oracle_vectors.txt"
