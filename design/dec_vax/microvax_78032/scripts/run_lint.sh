#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[microvax_78032] Running Verilator -Wall lint..."
run_eda verilator --lint-only -Wall --top-module dec_78032 "${SRC_FILES[@]}"
echo "[microvax_78032] Lint PASSED."
