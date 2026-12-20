#!/bin/sh
# Lint the MCM/70 RTL (system sources plus the reused Intel 8008 core).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
verilator --lint-only -Wall \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" \
  "$ROOT/design/intel_mcs8/intel_8008/board/intel_8008_bus.sv" \
  "$SYSTEM"/src/*.sv
echo "lint: PASS"
