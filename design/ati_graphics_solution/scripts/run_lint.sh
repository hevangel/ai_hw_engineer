#!/bin/sh
# Verilator -Wall lint of the synthesizable RTL; any warning fails.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S=$ROOT/src
echo "== lint (verilator -Wall)"
verilator --lint-only -Wall -I"$S" --top-module ati_graphics_solution \
    "$S/ati_gs_crtc.sv" "$S/ati_gs_vram.sv" "$S/ati_gs_font_rom.sv" \
    "$S/ati_gs_pixel.sv" "$S/ati_graphics_solution.sv"
echo "PASS: lint clean"
