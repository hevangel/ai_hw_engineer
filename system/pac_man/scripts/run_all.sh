#!/bin/sh
# Complete Pac-Man system verification: lint, board testbench,
# original-ROM regression with independent-oracle comparison, backend API
# test and synthesis check.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/work"

echo "== Pac-Man ROM images"
python3 "$SYSTEM/scripts/fetch_roms.py"

echo "== Lint (verilator --lint-only -Wall)"
verilator --lint-only -Wall -I"$ROOT/design/zilog_z80/src" \
    --top-module pac_man \
    "$ROOT/design/zilog_z80/src/zilog_z80.sv" \
    "$ROOT/design/zilog_z80/src/zilog_z80_alu.sv" \
    "$SYSTEM/src/pac_man.sv" \
    "$SYSTEM/src/pac_man_memory.sv" \
    "$SYSTEM/src/pac_man_video.sv" \
    "$SYSTEM/src/pac_man_wsg.sv" \
    "$SYSTEM/src/pac_man_io.sv"

echo "== Board testbench (boot, interrupts, VRAM drawn, coin)"
verilator --binary --timing -Wall -Wno-UNUSEDSIGNAL -Wno-PROCASSINIT \
    -I"$ROOT/design/zilog_z80/src" \
    --top-module tb_top --Mdir "$SYSTEM/work/obj_test" -j 4 \
    "$ROOT/design/zilog_z80/src/zilog_z80.sv" \
    "$ROOT/design/zilog_z80/src/zilog_z80_alu.sv" \
    "$SYSTEM/src/pac_man.sv" "$SYSTEM/src/pac_man_memory.sv" \
    "$SYSTEM/src/pac_man_video.sv" "$SYSTEM/src/pac_man_wsg.sv" \
    "$SYSTEM/src/pac_man_io.sv" "$SYSTEM/tb/tb_top.sv" \
    > "$SYSTEM/work/test_build.log" 2>&1
"$SYSTEM/work/obj_test/Vtb_top" "+rom=$SYSTEM/work/pac_man.hex"

echo "== Original ROM: oracle checkpoint, attract and play"
sh "$SYSTEM/scripts/build.sh"
python3 "$SYSTEM/scripts/test_software.py"

echo "== Backend HTTP API"
python3 "$SYSTEM/scripts/test_backend.py"

echo "== Synthesis check"
sh "$SYSTEM/scripts/run_synth.sh"

echo "PASS: Pac-Man complete system verification"
