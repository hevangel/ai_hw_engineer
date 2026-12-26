#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
verilator=${VERILATOR:-verilator}
"$verilator" --lint-only -Wall --top-module sst1_pci src/*.sv fbi/src/*.sv tmu/src/*.sv
"$verilator" --cc --exe --build -j 2 --top-module sst1_pci --Mdir work/obj \
    src/*.sv fbi/src/*.sv tmu/src/*.sv "$PWD/tb/sim.cpp"
work/obj/Vsst1_pci
