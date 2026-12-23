#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

echo "=== [philips_saa1099] Verilator lint ==="
verilator --lint-only -Wall --top-module philips_saa1099 "$DESIGN_DIR/src/philips_saa1099.sv"

echo "=== [philips_saa1099] Generating independent oracle vectors ==="
python3 "$SCRIPT_DIR/saa1099_oracle.py" "$WORK_DIR/oracle_vectors.txt" 1200

echo "=== [philips_saa1099] Building Verilator simulation ==="
verilator --cc --exe --build -O2 -Wall --top-module philips_saa1099 -j 4 \
    --Mdir "$WORK_DIR/obj_dir" -o tb_saa1099 \
    "$DESIGN_DIR/src/philips_saa1099.sv" \
    "$DESIGN_DIR/tb/tb_saa1099.cpp" > "$WORK_DIR/build.log" 2>&1

echo "=== [philips_saa1099] Running simulation ==="
"$WORK_DIR/obj_dir/tb_saa1099" "$WORK_DIR/oracle_vectors.txt"
