#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/build"
verilator --binary --timing -Wno-fatal --top-module tb_panel \
    --Mdir "$SYSTEM/build/obj_panel" \
    "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" \
    "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" \
    "$SYSTEM/src/mark8.sv" "$SYSTEM/tb/tb_panel.sv" \
    >"$SYSTEM/build/panel_build.log"
"$SYSTEM/build/obj_panel/Vtb_panel"
