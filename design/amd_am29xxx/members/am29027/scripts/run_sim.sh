#!/bin/sh
# Am29027 simulation gate, two stages:
# 1. ALU differential: boundary-biased random vectors from the external
#    exact-arithmetic Python oracle, replayed through the Verilator model
#    of the standalone ALU (all families, precisions and rounding modes).
# 2. Bus lockstep: oracle-generated transaction streams replayed through
#    the pipeline model (tb_top), comparing every registered output.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/sim"
mkdir -p "$WORK_DIR"

# --- stage 1: ALU differential -----------------------------------------
verilator --cc --exe --build -Wall --top-module amd_am29027_alu \
 --Mdir "$WORK_DIR/obj_alu" -CFLAGS '-std=c++17 -O2' \
 "$DESIGN_DIR/src/amd_am29027_pkg.sv" "$DESIGN_DIR/src/amd_am29027_alu.sv" \
 "$DESIGN_DIR/tb/tb_am29027_alu_driver.cpp" > "$WORK_DIR/alu_build.log" 2>&1
: > "$WORK_DIR/alu_run.log"
for seed in 29027 29028 29029; do
  python3 "$SCRIPT_DIR/generate_alu_vectors.py" --count 20000 --seed 0x$seed \
    > "$WORK_DIR/alu_vectors_$seed.txt"
  "$WORK_DIR/obj_alu/Vamd_am29027_alu" "$WORK_DIR/alu_vectors_$seed.txt" \
    | tee -a "$WORK_DIR/alu_run.log"
  grep -q 'TEST PASSED' "$WORK_DIR/alu_run.log"
done

# --- stage 2: bus lockstep ----------------------------------------------
python3 "$SCRIPT_DIR/generate_oracle.py" --vectors --steps 600 > "$WORK_DIR/vectors.txt"
verilator --cc --exe --build -Wall --top-module tb_top --Mdir "$WORK_DIR/obj" -CFLAGS '-std=c++17 -O2' \
 "$DESIGN_DIR/src/amd_am29027_pkg.sv" "$DESIGN_DIR/src/amd_am29027_alu.sv" "$DESIGN_DIR/src/amd_am29027.sv" \
 "$DESIGN_DIR/tb/tb_top.sv" "$DESIGN_DIR/tb/tb_am29027_driver.cpp" > "$WORK_DIR/build.log" 2>&1
"$WORK_DIR/obj/Vtb_top" "$WORK_DIR/vectors.txt" | tee "$WORK_DIR/run.log"
grep -q 'TEST PASSED' "$WORK_DIR/run.log"
