#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
"$SCRIPT_DIR/run_lint.sh"
"$SCRIPT_DIR/run_sim.sh"
"$SCRIPT_DIR/run_formal.sh"
"$SCRIPT_DIR/run_synth.sh"
echo "[microvax_78132] ALL GATES PASSED."
