#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[microvax_78032] Running Yosys synthesis (read_slang)..."
run_eda yosys -p "read_slang --top dec_78032 ${SRC_FILES[*]}; hierarchy -check -top dec_78032; synth -flatten -top dec_78032; check -assert; stat"
echo "[microvax_78032] Synthesis PASSED."
