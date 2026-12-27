#!/bin/sh
# TMS9918A CPU-port, status and frame-timing checks.
set -eu
DESIGN=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OBJ="$DESIGN/work/obj"
mkdir -p "$OBJ"
verilator --cc --exe --build -j 4 --assert -Wall --top-module ti_tms9918a \
    --Mdir "$OBJ" "$DESIGN/src/ti_tms9918a.sv" "$DESIGN/tb/vdp_harness.cpp" \
    > "$OBJ/build.log" 2>&1 || { tail -30 "$OBJ/build.log"; exit 1; }
"$OBJ/Vti_tms9918a"
