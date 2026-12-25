#!/bin/sh
set -e
cd "$(dirname "$0")/.."
. scripts/sources.sh
mkdir -p work
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim --top-module intel_82424tx_core \
    -o sim $SRC "$PWD/tb/tb_main.cpp" >work/build.log 2>&1 || { cat work/build.log; exit 1; }
./work/sim/sim
verilator --cc --exe --build -j 4 $VFLAGS --Mdir work/sim_host --top-module intel_82424tx \
    -o sim $SRC "$PWD/tb/tb_host.cpp" >work/build_host.log 2>&1 || { cat work/build_host.log; exit 1; }
./work/sim_host/sim
