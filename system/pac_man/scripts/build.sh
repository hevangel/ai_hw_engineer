#!/bin/sh
# Build the persistent Pac-Man RTL simulator (with the Surfer-ready waveform
# and JSON control bridge) and the independent oracle board.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/work/obj"
# --public-flat-rw exposes core internals to the waveform viewer.
verilator --cc --exe --build -j 4 --assert --public-flat-rw --trace-fst --trace-depth 2 \
    --top-module pac_man --Mdir "$SYSTEM/work/obj" \
    -I"$ROOT/design/zilog_z80/src" \
    "$ROOT/design/zilog_z80/src/zilog_z80.sv" \
    "$ROOT/design/zilog_z80/src/zilog_z80_alu.sv" \
    "$SYSTEM/src/pac_man.sv" "$SYSTEM/src/pac_man_memory.sv" \
    "$SYSTEM/src/pac_man_video.sv" "$SYSTEM/src/pac_man_wsg.sv" \
    "$SYSTEM/src/pac_man_video_memory.sv" \
    "$SYSTEM/src/pac_man_io.sv" \
    "$SYSTEM/host/simulator.cpp" > "$SYSTEM/work/build.log" 2>&1
[ "${1:-}" = "--sim-only" ] && exit 0
gcc -O2 -std=c99 -Wall -Wextra \
    -I "$ROOT/design/zilog_z80/references/superzazu_z80" \
    "$SYSTEM/scripts/oracle_board.c" \
    "$ROOT/design/zilog_z80/references/superzazu_z80/z80.c" \
    -o "$SYSTEM/work/oracle_board" -lm >> "$SYSTEM/work/build.log" 2>&1
echo "Built $SYSTEM/work/obj/Vpac_man and $SYSTEM/work/oracle_board"
