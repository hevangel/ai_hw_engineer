#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_cmctl] Running Verilator -Wall lint..."
run_eda verilator --lint-only -Wall --top-module dec_cmctl "${SRC_FILES[@]}"
echo "[dec_cmctl] Lint PASSED."
