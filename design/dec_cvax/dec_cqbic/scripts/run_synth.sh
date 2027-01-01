#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_cqbic] Running Yosys synthesis (read_slang)..."
run_eda yosys -p "read_slang --top dec_cqbic ${SRC_FILES[*]}; hierarchy -check -top dec_cqbic; synth -flatten -top dec_cqbic; check -assert; stat"
echo "[dec_cqbic] Synthesis PASSED."
