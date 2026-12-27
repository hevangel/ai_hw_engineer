#!/bin/sh
# Verilate the card into WORK/cosim/libvgaw.so. usage: build_cosim.sh [WORK]
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${1:-$ROOT/work}
. "$ROOT/scripts/rtl_files.sh"
VR=$(verilator --getenv VERILATOR_ROOT)
O=$WORK/cosim/obj
mkdir -p "$O"
od -An -v -tx1 "$WORK/inputs/vgawonder_v3.bin" | tr -s ' ' '\n' | sed '/^$/d' >"$WORK/cosim/rom.hex"
verilator --cc --build -j 4 -O2 -CFLAGS -fPIC -CFLAGS -O2 -Wno-fatal --x-assign 0 --x-initial 0 \
    --Mdir "$O" --top-module ati_vga_wonder +define+ATI_VGA_EXT -GMOUSE_TICK_CLKS=2000 -GROM_FILE="\"$WORK/cosim/rom.hex\"" \
    $VGA_SRCS $ATI_SRCS >"$WORK/cosim/build.log" 2>&1 || { tail -20 "$WORK/cosim/build.log"; exit 1; }
g++ -O1 -shared -fPIC -std=c++17 -I"$O" -I"$VR/include" -I"$VR/include/vltstd" \
    "$ROOT/tb/vgaw_cosim.cpp" "$O/Vati_vga_wonder__ALL.a" "$O/libverilated.a" \
    -o "$WORK/cosim/libvgaw.so" -lpthread
echo "PASS: $WORK/cosim/libvgaw.so"
