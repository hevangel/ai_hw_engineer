#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/sources.sh"
echo "[dec_78134] Running Verilator -Wall lint..."
run_eda verilator --lint-only -Wall --top-module dec_78134 "${SRC_FILES[@]}"
echo "[dec_78134] Lint PASSED."
