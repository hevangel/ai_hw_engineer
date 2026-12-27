#!/bin/sh
set -e
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$DIR/run_lint.sh"
sh "$DIR/run_formal.sh"
sh "$DIR/run_sim.sh"
sh "$DIR/run_synth.sh"
echo "=== ALL RCA 1802 CHECKS PASSED ==="
