#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
verilator=${VERILATOR:-verilator}
"$verilator" --lint-only -Wall --top-module sst1_fbi src/*.sv
"$verilator" --cc --exe --build -j 2 --top-module sst1_fbi --Mdir work/obj \
    src/*.sv "$PWD/tb/sim.cpp"
work/obj/Vsst1_fbi
if [ -n "${GLIDE_SST1:-}" ]; then
    python3 tb/glide_clear.py "$GLIDE_SST1"
    work/obj/Vsst1_fbi work/glide.trace
fi
