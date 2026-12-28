#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
verilator=${VERILATOR:-verilator}
"$verilator" --lint-only -Wall --top-module sst1_pci src/*.sv fbi/src/*.sv tmu/src/*.sv
"$verilator" --cc --exe --build -j 2 --top-module sst1_pci --Mdir work/obj \
    src/*.sv fbi/src/*.sv tmu/src/*.sv "$PWD/tb/sim.cpp"
work/obj/Vsst1_pci
if [ -n "${QUAKE_DRAW:-}" ]; then
    python3 tb/quake.py "${GLIDE_SST1:?GLIDE_SST1 is required for GLQuake}" "$QUAKE_DRAW"
    work/obj/Vsst1_pci work/quake.trace
fi
if [ -n "${TOMB_TRACE:-}" ]; then
    work/obj/Vsst1_pci "$TOMB_TRACE" "${LAST_SWAP:-60}"
fi
