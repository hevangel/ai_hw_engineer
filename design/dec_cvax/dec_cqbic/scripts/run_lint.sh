#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_cqbic] Running Verilator -Wall lint..."
run_eda verilator --lint-only -Wall --top-module dec_cqbic "${SRC_FILES[@]}"
echo "[dec_cqbic] Lint PASSED."
