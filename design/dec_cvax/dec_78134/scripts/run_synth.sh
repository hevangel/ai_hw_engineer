#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_78134] Running Yosys synthesis (read_slang)..."
run_eda yosys -p "read_slang --top dec_78134 ${SRC_FILES[*]}; hierarchy -check -top dec_78134; synth -flatten -top dec_78134; check -assert; stat"
echo "[dec_78134] Synthesis PASSED."
