#!/bin/sh
# Lint the Pac-Man board RTL plus the zilog_z80 core.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
verilator --lint-only -Wall -I"$ROOT/design/zilog_z80/src" \
    --top-module pac_man "$SYSTEM/scripts/z80_lint.vlt" \
    "$ROOT/design/zilog_z80/src/zilog_z80.sv" \
    "$ROOT/design/zilog_z80/src/zilog_z80_alu.sv" \
    "$SYSTEM/src/pac_man.sv" \
    "$SYSTEM/src/pac_man_memory.sv" \
    "$SYSTEM/src/pac_man_video.sv" \
    "$SYSTEM/src/pac_man_video_memory.sv" \
    "$SYSTEM/src/pac_man_wsg.sv" \
    "$SYSTEM/src/pac_man_io.sv"
echo "Lint OK"
