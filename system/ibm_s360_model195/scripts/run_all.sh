#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$HERE/scripts/run_lint.sh"
sh "$HERE/scripts/run_sim.sh"
sh "$HERE/scripts/run_synth.sh"
echo "=== ibm_s360_model195 all verification gates passed ==="
