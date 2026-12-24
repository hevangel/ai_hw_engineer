#!/bin/sh
# Complete SG-1000 verification: lint, board testbench, software regression
# against MAME, backend API test and synthesis check.
# Needs Verilator, Yosys, Python 3, MAME (set MAME=<path> if not on PATH) and
# network access to archive.org for the first run.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
. "$SYSTEM/scripts/sources.sh"
mkdir -p "$SYSTEM/work"

echo "== Cartridges"
python3 "$SYSTEM/scripts/make_testrom.py"
python3 "$SYSTEM/scripts/fetch_software.py"

echo "== Lint (verilator --lint-only -Wall)"
# Unconnected debug outputs are intentional. The other waivers cover the
# unchanged Z80 core and its shared defines; the VDP and PSG lint clean on
# their own (design/*/scripts/run_all.sh).
verilator --lint-only -Wall -Wno-PINCONNECTEMPTY -Wno-WIDTHEXPAND \
    -Wno-UNUSEDPARAM -Wno-UNUSEDSIGNAL $INC \
    --top-module sega_sg_1000 $RTL

echo "== Board testbench (memory and I/O decode, joypads, PSG WAIT)"
verilator --binary --timing -Wno-fatal -Wno-WIDTHEXPAND $INC --top-module tb_top \
    --Mdir "$SYSTEM/work/obj_tb" -j 4 $RTL "$SYSTEM/tb/tb_top.sv" \
    > "$SYSTEM/work/tb_build.log" 2>&1 || { tail -30 "$SYSTEM/work/tb_build.log"; exit 1; }
"$SYSTEM/work/obj_tb/Vtb_top"

echo "== Software regression against MAME"
sh "$SYSTEM/scripts/build.sh"
python3 "$SYSTEM/scripts/test_software.py"

echo "== Backend HTTP API"
python3 "$SYSTEM/scripts/test_backend.py"

echo "== Synthesis check"
sh "$SYSTEM/scripts/run_synth.sh"

echo "PASS: SG-1000 complete system verification"
