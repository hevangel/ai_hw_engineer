#!/bin/sh
# Run all IBM System/360 Model 30 verification gates: lint, simulation, synthesis.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

sh "$HERE/scripts/run_lint.sh"
sh "$HERE/scripts/run_sim.sh"
sh "$HERE/scripts/build.sh"
python3 "$HERE/scripts/test_backend.py"
sh "$HERE/scripts/run_synth.sh"

echo "=== ALL IBM S/360 MODEL 30 GATES PASSED ==="
