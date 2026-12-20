#!/bin/sh
# Verilator -Wall lint of the core, the DX and SX bus units and chip tops.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SRC=$(dirname "$SCRIPT_DIR")/src
SXSRC=$(dirname "$SCRIPT_DIR")/../intel_80386sx/src
CORE="$SRC/intel_80386_pkg.sv $SRC/intel_80386_decode.sv $SRC/intel_80386_divider.sv $SRC/intel_80386_core.sv"
verilator --lint-only -Wall -I"$SRC" --top-module intel_80386_core $CORE
verilator --lint-only -Wall -I"$SRC" --top-module intel_80386dx $CORE "$SRC/intel_80386_pfq.sv" "$SRC/intel_80386dx_bus.sv" "$SRC/intel_80386dx.sv"
verilator --lint-only -Wall -I"$SRC" --top-module intel_80386sx $CORE "$SRC/intel_80386_pfq.sv" "$SRC/intel_80386sx_bus.sv" "$SXSRC/intel_80386sx.sv"
echo "PASS: verilator -Wall lint (core, 386 DX, 386 SX)"
