#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
verilator --lint-only -Wall --top-module scelbi_8b \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" "$ROOT/design/intel_mcs8/intel_8008/board/intel_8008_bus.sv" "$SYSTEM/src/scelbi_8b.sv"
echo "SCELBI 8B strict lint passed"
