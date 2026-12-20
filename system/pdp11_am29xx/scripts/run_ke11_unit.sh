#!/bin/sh
# KE11-A unit test: the stepping unit against the one-step reference model
# (tb/ref/pdp11_ke11_ref.sv, written from SIMH pdp11_ke.c) over random and
# corner-case operands. Usage: sh scripts/run_ke11_unit.sh [N] [SEED]
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$SYSTEM/work/ke11"
verilator --cc --exe --build -O2 -j 4 -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
    --top-module ke11_tb --Mdir "$SYSTEM/work/ke11/obj" \
    "$SYSTEM/src/pdp11_ke11.sv" "$SYSTEM/tb/ref/pdp11_ke11_ref.sv" "$SYSTEM/tb/ke11_tb.sv" \
    "$SYSTEM/tb/ke11_test.cpp" > "$SYSTEM/work/ke11/build.log" 2>&1 || {
      tail -30 "$SYSTEM/work/ke11/build.log"; exit 1; }
"$SYSTEM/work/ke11/obj/Vke11_tb" "${1:-2000000}" "${2:-1}" | tee "$SYSTEM/work/ke11/unit.log"
grep -q "^PASS" "$SYSTEM/work/ke11/unit.log"
