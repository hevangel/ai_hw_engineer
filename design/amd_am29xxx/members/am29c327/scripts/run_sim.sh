#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"
JOBS=$(nproc 2>/dev/null || echo 2)

python3 "$SCRIPT_DIR/generate_oracle.py" --check-table
python3 "$SCRIPT_DIR/generate_oracle.py" --alu-vectors "$WORK_DIR/alu_vectors.txt" --cases 50000
verilator --cc --exe --build -j "$JOBS" -Wall --x-initial 0 --top-module amd_am29c327_alu \
  -I"$DESIGN_DIR/src" \
  --Mdir "$WORK_DIR/alu_obj" -CFLAGS '-std=c++17 -O1' \
  "$DESIGN_DIR/src/amd_am29c327_dec.sv" \
  "$DESIGN_DIR/src/amd_am29c327_fmul.sv" \
  "$DESIGN_DIR/src/amd_am29c327_fadd.sv" \
  "$DESIGN_DIR/src/amd_am29c327_fenc.sv" \
  "$DESIGN_DIR/src/amd_am29c327_alu.sv" \
  "$DESIGN_DIR/tb/tb_am29c327_alu.cpp" > "$WORK_DIR/alu_build.log" 2>&1
"$WORK_DIR/alu_obj/Vamd_am29c327_alu" "$WORK_DIR/alu_vectors.txt" | tee "$WORK_DIR/alu_run.log"
grep -q 'TEST PASSED:' "$WORK_DIR/alu_run.log"

python3 "$SCRIPT_DIR/generate_oracle.py" "$WORK_DIR/vectors.txt"
verilator --cc --exe --build -j "$JOBS" -Wall --x-initial 0 --top-module tb_top \
  -I"$DESIGN_DIR/src" \
  --Mdir "$WORK_DIR/chip_obj" -CFLAGS '-std=c++17 -O1' \
  "$DESIGN_DIR/src/amd_am29c327_dec.sv" \
  "$DESIGN_DIR/src/amd_am29c327_fmul.sv" \
  "$DESIGN_DIR/src/amd_am29c327_fadd.sv" \
  "$DESIGN_DIR/src/amd_am29c327_fenc.sv" \
  "$DESIGN_DIR/src/amd_am29c327_alu.sv" \
  "$DESIGN_DIR/src/amd_am29c327.sv" \
  "$DESIGN_DIR/tb/tb_top.sv" \
  "$DESIGN_DIR/tb/tb_am29c327_driver.cpp" > "$WORK_DIR/chip_build.log" 2>&1
"$WORK_DIR/chip_obj/Vtb_top" "$WORK_DIR/vectors.txt" | tee "$WORK_DIR/chip_run.log"
grep -q 'TEST PASSED:' "$WORK_DIR/chip_run.log"
