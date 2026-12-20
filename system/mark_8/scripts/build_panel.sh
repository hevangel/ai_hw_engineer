#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/build"
verilator --cc --exe --build -j 4 -Wno-fatal --top-module mark8 \
    --Mdir "$SYSTEM/build/obj_panel" \
    "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" \
    "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" \
    "$SYSTEM/src/mark8.sv" "$SYSTEM/host/simulator.cpp" \
    >"$SYSTEM/build/panel_build.log"
echo "Mark-8 panel simulator built at $SYSTEM/build/obj_panel/Vmark8"
