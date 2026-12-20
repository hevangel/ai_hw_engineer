#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
verilator --lint-only -Wall --top-module sim8_01 \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" \
  "$SYSTEM/src/tty_interface.sv" \
  "$SYSTEM/src/sim8_01.sv"
echo "sim8_01 lint passed"
