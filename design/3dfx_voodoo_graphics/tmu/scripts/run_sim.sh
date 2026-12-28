#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
verilator=${VERILATOR:-verilator}
"$verilator" --lint-only -Wall --top-module sst1_tmu src/*.sv ../fbi/src/sst1_combine.sv
"$verilator" --cc --exe --build -j 2 --top-module sst1_tmu --Mdir work/obj \
    src/*.sv ../fbi/src/sst1_combine.sv "$PWD/tb/sim.cpp"
work/obj/Vsst1_tmu
