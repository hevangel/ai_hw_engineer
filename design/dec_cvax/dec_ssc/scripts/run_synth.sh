#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_ssc] Running Yosys synthesis (read_slang)..."
run_eda yosys -p "read_slang --top dec_ssc ${SRC_FILES[*]}; hierarchy -check -top dec_ssc; synth -flatten -top dec_ssc; check -assert; stat"
echo "[dec_ssc] Synthesis PASSED."
