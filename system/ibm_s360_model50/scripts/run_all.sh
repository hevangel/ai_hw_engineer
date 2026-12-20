#!/bin/sh
# Run all IBM System/360 Model 50 verification gates.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

sh "$HERE/run_lint.sh"
sh "$HERE/run_sim.sh"
sh "$HERE/run_synth.sh"

echo "IBM S360 MODEL 50 COMPLETE FLOW PASSED"
