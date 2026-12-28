#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
verilator=${VERILATOR:-verilator}
"$verilator" --lint-only -Wall --top-module sst1_board src/*.sv fbi/src/*.sv tmu/src/*.sv
"$verilator" --cc --exe --build -j 2 --top-module sst1_board --Mdir work/board \
    src/*.sv fbi/src/*.sv tmu/src/*.sv "$PWD/tb/board.cpp"
work/board/Vsst1_board
