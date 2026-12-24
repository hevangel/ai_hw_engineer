#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.."
. design/cyrix_cx5x86/cyrix_cx5x86/scripts/sources.sh
verilator --lint-only -Wall --top-module cyrix_cx5x86 "${includes[@]}" "${chip[@]}"
echo "PASS: verilator -Wall lint (Cyrix 5x86)"
