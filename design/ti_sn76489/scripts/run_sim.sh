#!/bin/sh
# SN76489AN checks against the vendored emu76489 and the TI noise register.
set -eu
DESIGN=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OBJ="$DESIGN/work/obj"
mkdir -p "$OBJ"
gcc -O2 -std=c99 -c "$DESIGN/references/emu76489/emu76489.c" -o "$OBJ/emu76489.o"
verilator --cc --exe --build -j 4 --assert -Wall \
    -CFLAGS "-I$DESIGN/references/emu76489" -LDFLAGS "$OBJ/emu76489.o" \
    --top-module ti_sn76489an --Mdir "$OBJ" \
    "$DESIGN/src/ti_sn76489an.sv" "$DESIGN/tb/sn_harness.cpp" \
    > "$OBJ/build.log" 2>&1 || { tail -30 "$OBJ/build.log"; exit 1; }
"$OBJ/Vti_sn76489an"
