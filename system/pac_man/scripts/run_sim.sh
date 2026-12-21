#!/bin/sh
# Build and run the Pac-Man board testbench as a quick functional smoke test.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/work"
python3 "$SYSTEM/scripts/fetch_roms.py" "$@"
mkdir -p "$SYSTEM/work/obj_sim"

verilator --binary --timing --timescale 1ns/1ps -Wall -Wno-UNUSEDSIGNAL -Wno-PROCASSINIT \
    -I"$ROOT/design/zilog_z80/src" \
    --top-module tb_top "$SYSTEM/scripts/z80_lint.vlt" --Mdir "$SYSTEM/work/obj_sim" -j 4 \
    "$ROOT/design/zilog_z80/src/zilog_z80.sv" \
    "$ROOT/design/zilog_z80/src/zilog_z80_alu.sv" \
    "$SYSTEM/src/pac_man.sv" "$SYSTEM/src/pac_man_memory.sv" \
    "$SYSTEM/src/pac_man_video.sv" "$SYSTEM/src/pac_man_wsg.sv" \
    "$SYSTEM/src/pac_man_video_memory.sv" \
    "$SYSTEM/src/pac_man_io.sv" "$SYSTEM/tb/tb_top.sv" \
    > "$SYSTEM/work/sim_build.log" 2>&1
"$SYSTEM/work/obj_sim/Vtb_top" "+rom=$SYSTEM/work/pac_man.hex"
echo "Sim OK"
