#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/build"
cd "$SYSTEM"
verilator --cc --exe --build --timing --top-module sim8_01 \
  -Mdir build/obj_host \
  --CFLAGS "-std=c++17" \
  host/simulator.cpp \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" \
  src/tty_interface.sv src/sim8_01.sv
echo "SIM8-01 host simulator built"
