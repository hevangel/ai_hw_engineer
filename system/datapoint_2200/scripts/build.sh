#!/bin/sh
# Build the machine simulator used by the panel and the system tests.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
[ -f /opt/eda/env.sh ] && . /opt/eda/env.sh
OBJ=${1:-$SYSTEM/work/obj}
mkdir -p "$OBJ"
echo "Building the Datapoint 2200 simulator in $OBJ"
verilator --cc --exe --build -j "${JOBS:-4}" -O3 --x-assign fast --x-initial fast --trace-fst \
    -MAKEFLAGS "OPT_FAST=-O2 OPT_SLOW=-Os" \
    -CFLAGS "-O3 -std=c++17" -I"$SYSTEM/src" -Wall ${VERILATOR_FLAGS:-} --top-module datapoint_2200_top -Mdir "$OBJ" \
    "$SYSTEM"/src/*.sv "$SYSTEM/host/simulator.cpp" -o Vdatapoint_2200_top >"$OBJ/build.log" 2>&1 ||
    { tail -40 "$OBJ/build.log"; exit 1; }
