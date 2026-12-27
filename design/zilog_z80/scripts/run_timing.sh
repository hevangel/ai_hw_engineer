#!/bin/sh
# T-state totals of zilog_z80_timed against the pinned superzazu/z80 oracle.
set -eu
DESIGN=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OBJ="$DESIGN/work/obj_timing"
mkdir -p "$OBJ"
gcc -O2 -std=c99 -c "$DESIGN/references/superzazu_z80/z80.c" -o "$OBJ/z80_ref.o"
verilator --cc --exe --build -j 4 --assert -Wno-fatal -Wno-MULTIDRIVEN \
    -CFLAGS "-I$DESIGN/references/superzazu_z80" -LDFLAGS "$OBJ/z80_ref.o" \
    -I"$DESIGN/src" --top-module zilog_z80_timed --Mdir "$OBJ" \
    "$DESIGN/src/zilog_z80_alu.sv" "$DESIGN/src/zilog_z80.sv" \
    "$DESIGN/src/zilog_z80_timed.sv" "$DESIGN/tb/timing_harness.cpp" \
    > "$OBJ/build.log" 2>&1 || { tail -30 "$OBJ/build.log"; exit 1; }
# The emulator reports undefined ED encodings on stderr.
"$OBJ/Vzilog_z80_timed" 2>/dev/null
