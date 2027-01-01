#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_cmctl] Running Yosys synthesis (read_slang)..."
run_eda yosys -p "read_slang --top dec_cmctl ${SRC_FILES[*]}; hierarchy -check -top dec_cmctl; synth -flatten -top dec_cmctl; check -assert; stat"
echo "[dec_cmctl] Synthesis PASSED."
