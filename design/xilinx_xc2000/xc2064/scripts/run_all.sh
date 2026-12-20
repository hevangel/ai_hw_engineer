#!/bin/sh
# Complete XC2064 verification flow: lint, simulation with the oracle checks, formal,
# synthesis. Reference files are fetched into work/refs on first use.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
"$SCRIPT_DIR/run_lint.sh"
"$SCRIPT_DIR/run_sim.sh"
"$SCRIPT_DIR/run_formal.sh"
"$SCRIPT_DIR/run_synth.sh"
echo "=== XC2064: all verification steps passed ==="
