#!/bin/sh
# Build and run the randomized differential verification suites for the
# IBM System/360 FPU and CPU core against independent A22-6821-7 models.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
SRC="$HERE/src"
DIFF="$HERE/tools/diff_verify"
WORK="$HERE/work/diff"
mkdir -p "$WORK"

echo "=== Building & running ibm_s360_fpu differential verifier ==="
verilator --cc --exe --build -j 0 --Mdir "$WORK/fpu_obj" \
    -Wno-DECLFILENAME -I"$SRC" \
    --top-module ibm_s360_fpu \
    "$SRC/ibm_s360_fpu.sv" "$DIFF/fpu_diff.cpp" \
    > "$WORK/fpu_build.log" 2>&1
"$WORK/fpu_obj/Vibm_s360_fpu"

echo "=== Building & running ibm_s360_cpu differential verifier ==="
verilator --cc --exe --build -j 0 --Mdir "$WORK/cpu_obj" \
    -Wno-DECLFILENAME -I"$SRC" \
    --top-module ibm_s360_cpu \
    "$SRC/ibm_s360_psw.sv" "$SRC/ibm_s360_addr.sv" \
    "$SRC/ibm_s360_alu.sv" "$SRC/ibm_s360_fpu.sv" "$SRC/ibm_s360_channel.sv" \
    "$SRC/ibm_s360_cpu.sv" "$DIFF/cpu_diff.cpp" \
    > "$WORK/cpu_build.log" 2>&1
"$WORK/cpu_obj/Vibm_s360_cpu"
