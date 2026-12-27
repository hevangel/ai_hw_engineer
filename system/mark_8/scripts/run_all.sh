#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$SYSTEM/scripts/run_lint.sh"
sh "$SYSTEM/scripts/run_sim.sh"
sh "$SYSTEM/scripts/run_synth.sh"
sh "$SYSTEM/scripts/build_panel.sh"
python3 "$SYSTEM/scripts/test_backend.py"
echo "Mark-8 complete flow passed"
