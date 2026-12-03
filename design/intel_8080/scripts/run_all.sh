#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$DESIGN_DIR/work/lint"
echo '=== Intel 8080 RTL Verilator -Wall lint ==='
verilator --lint-only -Wall --top-module intel_8080 \
    "$DESIGN_DIR/src/intel_8080_alu.sv" "$DESIGN_DIR/src/intel_8080.sv" \
    > "$DESIGN_DIR/work/lint/rtl.log" 2>&1
echo '=== Intel 8080 native top Verilator -Wall lint ==='
verilator --lint-only -Wall --top-module intel_8080_native \
    "$DESIGN_DIR/src/intel_8080_alu.sv" "$DESIGN_DIR/src/intel_8080.sv" "$DESIGN_DIR/src/intel_8080_native.sv" \
    > "$DESIGN_DIR/work/lint/native.log" 2>&1
sh "$SCRIPT_DIR/run_formal.sh"
sh "$SCRIPT_DIR/run_alu.sh"
sh "$SCRIPT_DIR/run_units.sh"
sh "$SCRIPT_DIR/run_bus.sh"
sh "$SCRIPT_DIR/run_native.sh"
sh "$SCRIPT_DIR/run_native_software.sh"
sh "$SCRIPT_DIR/run_mutation.sh"
sh "$SCRIPT_DIR/run_negative.sh"
sh "$SCRIPT_DIR/run_software.sh"
if [ "${I8080_LONG:-0}" = 1 ]; then sh "$SCRIPT_DIR/run_exerciser.sh"; fi
sh "$SCRIPT_DIR/run_sim.sh"
sh "$SCRIPT_DIR/run_synth.sh"
echo '=== Intel 8080 complete verification PASSED ==='
