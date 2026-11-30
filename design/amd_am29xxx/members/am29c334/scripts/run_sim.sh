#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"
rm -rf "$WORK_DIR/obj"
python3 "$SCRIPT_DIR/generate_oracle.py" "$WORK_DIR/vectors.txt"
verilator --cc --exe --build -j "$(nproc 2>/dev/null || echo 2)" -Wall --top-module tb_top --Mdir "$WORK_DIR/obj" -CFLAGS '-std=c++17 -O2' \
  "$DESIGN_DIR/src/amd_am29c334.sv" "$DESIGN_DIR/tb/tb_top.sv" "$DESIGN_DIR/tb/regfile_driver.cpp" \
  > "$WORK_DIR/build.log" 2>&1
"$WORK_DIR/obj/Vtb_top" "$WORK_DIR/vectors.txt" | tee "$WORK_DIR/run.log"
grep -q 'TEST PASSED:' "$WORK_DIR/run.log"
