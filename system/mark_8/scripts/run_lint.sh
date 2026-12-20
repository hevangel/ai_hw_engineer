#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/build"
verilator --lint-only -Wall --top-module mark8 \
    "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" \
    "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" \
    "$SYSTEM/src/mark8.sv"
echo "Mark-8 strict lint passed"
