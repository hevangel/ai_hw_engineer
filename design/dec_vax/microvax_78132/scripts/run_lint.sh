#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[microvax_78132] Running Verilator -Wall lint..."
run_eda verilator --lint-only -Wall --top-module dec_78132 "${SRC_FILES[@]}"
echo "[microvax_78132] Lint PASSED (0 warnings)."
