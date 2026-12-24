#!/bin/sh
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
verilator --lint-only -Wall -Wno-DECLFILENAME --top-module intel_82378ib_core "$HERE"/src/*.sv
echo "lint: PASS"
