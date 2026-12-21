#!/bin/sh
# Verilator -Wall lint of the synthesizable RTL for each VARIANT
# (0 CW16800-A, 1 CW16800-B, 2 18700 GS-SC); any warning fails.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S=$ROOT/src
for v in 0 1 2; do
    echo "== lint (verilator -Wall) VARIANT=$v"
    verilator --lint-only -Wall -I"$S" --top-module ati_graphics_solution -GVARIANT=$v \
        "$S/ati_gs_crtc.sv" "$S/ati_gs_vram.sv" "$S/ati_gs_font_rom.sv" \
        "$S/ati_gs_pixel.sv" "$S/ati_graphics_solution.sv"
done
echo "PASS: lint clean for all three variants"
