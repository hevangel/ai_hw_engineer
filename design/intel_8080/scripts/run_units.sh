#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
sh "$SCRIPT_DIR/check_oracle.sh"
# Optional $1: alternate CPU source (negative control); default is the current RTL.
CPU=${1:-$DESIGN_DIR/src/intel_8080.sv}
WORK_DIR=${UNITS_WORK_DIR:-$DESIGN_DIR/work/units}
mkdir -p "$WORK_DIR"
gcc -std=c99 -O2 "$SCRIPT_DIR/oracle_units.c" \
    "$DESIGN_DIR/../amd_am9080/references/superzazu/i8080.c" -o "$WORK_DIR/oracle_units"
"$WORK_DIR/oracle_units" "$WORK_DIR/units.bundle"
verilator --lint-only -Wall --timing --top-module tb_software \
    "$DESIGN_DIR/src/intel_8080_alu.sv" "$CPU" "$DESIGN_DIR/tb/tb_software.sv"
verilator --binary --timing --top-module tb_software -j 4 --Mdir "$WORK_DIR/obj" -o i8080_units \
    "$DESIGN_DIR/src/intel_8080_alu.sv" "$CPU" "$DESIGN_DIR/tb/tb_software.sv" \
    > "$WORK_DIR/build.log" 2>&1
"$WORK_DIR/obj/i8080_units" "+UNITFILE=$WORK_DIR/units.bundle" > "$WORK_DIR/units.log" 2>&1
cat "$WORK_DIR/units.log"
if grep -Eq '%Fatal|%Error|Assertion failed' "$WORK_DIR/units.log"; then exit 1; fi
grep -q 'TEST PASSED: 8192 cases, all 256 opcodes' "$WORK_DIR/units.log"
