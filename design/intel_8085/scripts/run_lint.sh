#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"

verilator --lint-only -Wall --top-module intel_8085 \
    "$SRC/intel_8085_alu.sv" "$SRC/intel_8085.sv"
verilator --lint-only -Wall --top-module intel_8085_chip \
    "$SRC/intel_8085_alu.sv" "$SRC/intel_8085.sv" "$SRC/intel_8085_chip.sv"
echo "=== Intel 8085 Verilator lint PASSED ==="
