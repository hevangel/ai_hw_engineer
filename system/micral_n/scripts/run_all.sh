#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
verilator --lint-only -Wall --top-module micral_n \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" "$ROOT/design/intel_mcs8/intel_8008/board/intel_8008_bus.sv" "$SYSTEM/src/micral_n.sv"
sh "$SYSTEM/scripts/run_sim.sh"
python3 "$SYSTEM/scripts/test_backend.py"
python3 "$SYSTEM/scripts/test_panel_cli.py"
