#!/bin/sh
# Verilator strict lint for Intel 80186.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"

verilator --lint-only -Wall --top-module intel_80186_chip \
    "$SRC/intel_80186_pkg.sv" \
    "$SRC/intel_80186_alu.sv" \
    "$SRC/intel_80186_shift.sv" \
    "$SRC/intel_80186_muldiv.sv" \
    "$SRC/intel_80186_eu.sv" \
    "$SRC/intel_80186_clkgen.sv" \
    "$SRC/intel_80186_cs.sv" \
    "$SRC/intel_80186_timers.sv" \
    "$SRC/intel_80186_dma.sv" \
    "$SRC/intel_80186_pic.sv" \
    "$SRC/intel_80186_pcb.sv" \
    "$SRC/intel_80186_biu.sv" \
    "$SRC/intel_80186_chip.sv"
echo "=== Intel 80186 Verilator lint PASSED ==="
