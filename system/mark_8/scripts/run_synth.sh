#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/build"
cat >"$SYSTEM/build/synth.ys" <<EOF
read_verilog -sv -DSYNTHESIS \
  $ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv \
  $ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv \
  $SYSTEM/src/mark8.sv
synth -top mark8
stat
EOF
yosys -q "$SYSTEM/build/synth.ys"
echo "Mark-8 synthesis passed"
