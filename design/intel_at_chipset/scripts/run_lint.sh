#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
FAM_DIR=$(dirname "$SCRIPT_DIR")
DESIGN_ROOT=$(dirname "$FAM_DIR")

verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
    --top-module intel_82230 \
    "$DESIGN_ROOT/intel_8259/src/intel_8259.sv" \
    "$FAM_DIR/intel_82230/src/intel_82230.sv"
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-TIMESCALEMOD \
    --top-module intel_82231 \
    "$DESIGN_ROOT/intel_8253_8254/src/intel_8253_8254.sv" \
    "$DESIGN_ROOT/intel_8237/src/intel_8237.sv" \
    "$FAM_DIR/intel_82231/src/intel_82231.sv"
echo "=== Intel 82230 / 82231 Verilator lint PASSED ==="
