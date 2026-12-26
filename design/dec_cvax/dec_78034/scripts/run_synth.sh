#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_78034] Running Yosys synthesis (read_slang)..."
run_eda yosys -p "read_slang --top dec_78034 ${SRC_FILES[*]}; hierarchy -check -top dec_78034; synth -flatten -top dec_78034; check -assert; stat"
echo "[dec_78034] Synthesis PASSED."
