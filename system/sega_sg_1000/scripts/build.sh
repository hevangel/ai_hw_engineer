#!/bin/sh
# Build the persistent SG-1000 RTL simulator.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
. "$SYSTEM/scripts/sources.sh"
mkdir -p "$SYSTEM/work/obj"
# Width warnings come from the verified Z80 ALU on Verilator 5.0x releases.
verilator --cc --exe --build -j 4 -O3 --assert --trace-fst --trace-depth 2 \
    -Wno-WIDTH -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-WIDTHCONCAT -Wno-MULTIDRIVEN \
    -CFLAGS -O2 $INC --top-module sega_sg_1000 --Mdir "$SYSTEM/work/obj" \
    $RTL "$SYSTEM/host/simulator.cpp" > "$SYSTEM/work/build.log" 2>&1 || {
    tail -30 "$SYSTEM/work/build.log"; exit 1; }
echo "Built $SYSTEM/work/obj/Vsega_sg_1000"
