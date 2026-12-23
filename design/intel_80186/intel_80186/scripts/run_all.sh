#!/bin/sh
# End-to-end verification entry point for Intel 80186.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

echo "=== Intel 80186: Full Verification Suite ==="
sh "$SCRIPT_DIR/run_lint.sh"
sh "$SCRIPT_DIR/run_formal.sh"
sh "$SCRIPT_DIR/run_vectors.sh"
sh "$SCRIPT_DIR/run_peripherals.sh"
sh "$SCRIPT_DIR/run_software.sh"
sh "$SCRIPT_DIR/run_sim.sh"
sh "$SCRIPT_DIR/run_synth.sh"
echo "=== ALL Intel 80186 CHECKS PASSED ==="
