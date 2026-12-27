#!/bin/sh
# Verilate the card into WORK/cosim/libvgawp.so with a given BIOS image (first
# 32 KB). usage: build_cosim.sh [WORK]    The ROM is loaded from
# WORK/cosim/rom.hex, which is rewritten per BIOS by check_frames.py.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${1:-$ROOT/work}
. "$ROOT/scripts/rtl_files.sh"
VR=$(verilator --getenv VERILATOR_ROOT)
O=$WORK/cosim/obj
mkdir -p "$O"
# prefix Vati_vga_wonder: the C interface is shared with the 18800
verilator --cc --build -j 4 -O2 -CFLAGS -fPIC -CFLAGS -O2 -Wno-fatal --x-assign 0 --x-initial 0 \
    --Mdir "$O" --top-module ati_vga_wonder_plus --prefix Vati_vga_wonder +define+ATI_VGA_EXT \
    -GMOUSE_TICK_CLKS=2000 -GROM_FILE="\"$WORK/cosim/rom.hex\"" \
    $VGA_SRCS $ATI_SRCS >"$WORK/cosim/build.log" 2>&1 || { tail -20 "$WORK/cosim/build.log"; exit 1; }
g++ -O1 -shared -fPIC -std=c++17 -DATI_PLUS -I"$O" -I"$VR/include" -I"$VR/include/vltstd" \
    "$ROOT/../vga_wonder/tb/vgaw_cosim.cpp" "$O/Vati_vga_wonder__ALL.a" "$O/libverilated.a" \
    -o "$WORK/cosim/libvgawp.so" -lpthread
echo "PASS: $WORK/cosim/libvgawp.so"
