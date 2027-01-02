#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_dc509] Running Yosys synthesis (read_slang)..."
run_eda yosys -p "read_slang --top dec_dc509 ${SRC_FILES[*]}; hierarchy -check -top dec_dc509; synth -flatten -top dec_dc509; check -assert; stat"
echo "[dec_dc509] Synthesis PASSED."
