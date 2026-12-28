#!/bin/sh
set -e
. "$(dirname "$0")/sources.sh"
verilator --lint-only $VFLAGS --top-module intel_82378ib $SRC
echo "lint: PASS"
