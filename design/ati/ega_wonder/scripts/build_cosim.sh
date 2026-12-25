#!/bin/sh
# Verilate src/ati_egaw_gate.sv and link tb/egaw_cosim.cpp into
# work/cosim/libegaw.so, the RTL card for rom_run.py --card rtl.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${EGAW_WORK_DIR:-$ROOT/work}
VR=$(verilator --getenv VERILATOR_ROOT)
O=$WORK/cosim/obj
mkdir -p "$O"
echo "== build RTL co-simulation library"
verilator --cc --build -j 4 -CFLAGS -fPIC -CFLAGS -O1 --Mdir "$O" \
    --top-module ati_egaw_gate "$ROOT/src/ati_egaw_gate.sv" >"$WORK/cosim/build.log" 2>&1 || {
    tail -20 "$WORK/cosim/build.log"; exit 1; }
g++ -O1 -shared -fPIC -std=c++17 -I"$O" -I"$VR/include" -I"$VR/include/vltstd" \
    "$ROOT/tb/egaw_cosim.cpp" "$O/Vati_egaw_gate__ALL.a" "$O/libverilated.a" \
    -o "$WORK/cosim/libegaw.so" -lpthread
echo "PASS: $WORK/cosim/libegaw.so"
