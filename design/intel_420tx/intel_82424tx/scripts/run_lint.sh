#!/bin/sh
set -e
cd "$(dirname "$0")/.."
. scripts/sources.sh
verilator --lint-only $VFLAGS --top-module intel_82424tx $SRC
echo "lint: PASS"
