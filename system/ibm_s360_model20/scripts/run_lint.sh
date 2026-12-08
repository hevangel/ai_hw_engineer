#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$HERE/../../design/ibm_system360"
echo "=== ibm_s360_model20 RTL lint (Verilator -Wall) ==="
verilator --lint-only -Wall --top-module ibm_s360_model20 \
    "$S360/src/ibm_s360_m20_cpu.sv" "$HERE/src/ibm_s360_model20.sv"
echo "lint clean"
