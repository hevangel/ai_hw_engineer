#!/bin/sh
# Directed checks against the data book tables.
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=$HERE/work
mkdir -p "$W"
verilator --cc --exe --build -Wall -Wno-DECLFILENAME --top-module intel_82378ib_core \
    --Mdir "$W/obj" -o sim "$HERE"/src/*.sv "$HERE"/tb/tb_main.cpp > "$W/verilator.log" 2>&1 ||
    { echo "build FAILED: $W/verilator.log" >&2; exit 1; }
"$W/obj/sim"
