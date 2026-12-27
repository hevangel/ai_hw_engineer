#!/bin/sh
# Regression for the RAMQD/RAMQU shift-input race: Q's shift input wired to
# the slice's own F0/F3 must take the current word's bit at the rising edge.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/race"
mkdir -p "$WORK_DIR"
echo '=== Am2901 RAMQD/RAMQU shift-input race ==='
verilator --cc --exe --build -Wall -fno-dfg --top-module race_top \
    --Mdir "$WORK_DIR/obj" -CFLAGS '-std=c++17 -O2' \
    "$DESIGN_DIR/src/amd_am2901_alu.sv" "$DESIGN_DIR/src/amd_am2901.sv" \
    "$DESIGN_DIR/tb/race_top.sv" "$DESIGN_DIR/tb/race_driver.cpp" > "$WORK_DIR/build.log" 2>&1 \
    || { cat "$WORK_DIR/build.log"; exit 1; }
"$WORK_DIR/obj/Vrace_top" > "$WORK_DIR/run.log" 2>&1 || { cat "$WORK_DIR/run.log"; exit 1; }
cat "$WORK_DIR/run.log"
grep -q 'TEST PASSED: RAMQD/RAMQU shift-input race' "$WORK_DIR/run.log"
