#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
BASE_DIR="$(dirname "$DESIGN_DIR")/am29524"
WORK_DIR="$DESIGN_DIR/work/sim"
rm -rf "$WORK_DIR/obj"
mkdir -p "$WORK_DIR"
python3 "$BASE_DIR/scripts/generate_oracle.py" --variant-9525 --out "$WORK_DIR/vectors.txt"
verilator --cc --exe --build -Wall --top-module tb_top --Mdir "$WORK_DIR/obj" -CFLAGS '-std=c++17 -O2' \
 "$BASE_DIR/src/amd_am29524.sv" "$DESIGN_DIR/src/amd_am29525.sv" "$DESIGN_DIR/tb/tb_top.sv" "$BASE_DIR/tb/tb_am29524_driver.cpp" > "$WORK_DIR/build.log" 2>&1
"$WORK_DIR/obj/Vtb_top" "$WORK_DIR/vectors.txt" | tee "$WORK_DIR/run.log"
grep -q 'TEST PASSED:' "$WORK_DIR/run.log"
