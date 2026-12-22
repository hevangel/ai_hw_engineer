#!/bin/sh
# Verilator strict lint for Intel 80188.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SHARED_SRC="$DESIGN_DIR/../intel_80186/src"
SRC="$DESIGN_DIR/src"

verilator --lint-only -Wall --top-module intel_80188_chip \
    "$SHARED_SRC/intel_80186_pkg.sv" \
    "$SHARED_SRC/intel_80186_alu.sv" \
    "$SHARED_SRC/intel_80186_shift.sv" \
    "$SHARED_SRC/intel_80186_muldiv.sv" \
    "$SHARED_SRC/intel_80186_eu.sv" \
    "$SHARED_SRC/intel_80186_clkgen.sv" \
    "$SHARED_SRC/intel_80186_cs.sv" \
    "$SHARED_SRC/intel_80186_timers.sv" \
    "$SHARED_SRC/intel_80186_dma.sv" \
    "$SHARED_SRC/intel_80186_pic.sv" \
    "$SHARED_SRC/intel_80186_pcb.sv" \
    "$SRC/intel_80188_biu.sv" \
    "$SRC/intel_80188_chip.sv"
echo "=== Intel 80188 Verilator lint PASSED ==="
