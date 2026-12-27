#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
YM_DIR="$DESIGN_DIR/../yamaha_ym3812"
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

echo "=== [adlib_msc] Verilator lint ==="
verilator --lint-only -Wall --top-module adlib_msc \
    "$YM_DIR/src/ym3812_tables_pkg.sv" \
    "$YM_DIR/src/ym3812_dac_enc.sv" \
    "$YM_DIR/src/yamaha_ym3812.sv" \
    "$DESIGN_DIR/src/adlib_msc.sv"

echo "=== [adlib_msc] Generating independent YM3812 oracle vectors ==="
python3 "$YM_DIR/scripts/ym3812_oracle.py" "$WORK_DIR/oracle_vectors.txt" 2200

echo "=== [adlib_msc] Building Verilator simulation ==="
verilator --cc --exe --build -O2 -Wall --top-module adlib_msc -j 4 \
    --Mdir "$WORK_DIR/obj_dir" -o tb_adlib_msc \
    "$YM_DIR/src/ym3812_tables_pkg.sv" \
    "$YM_DIR/src/ym3812_dac_enc.sv" \
    "$YM_DIR/src/yamaha_ym3812.sv" \
    "$DESIGN_DIR/src/adlib_msc.sv" \
    "$DESIGN_DIR/tb/tb_adlib_msc.cpp" > "$WORK_DIR/build.log" 2>&1

echo "=== [adlib_msc] Running ISA card simulation ==="
"$WORK_DIR/obj_dir/tb_adlib_msc" "$WORK_DIR/oracle_vectors.txt"
