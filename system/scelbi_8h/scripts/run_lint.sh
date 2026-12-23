#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
SRCS="$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv $ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv $ROOT/design/intel_mcs8/intel_8008/board/intel_8008_bus.sv $ROOT/system/scelbi_8b/src/scelbi_8b.sv"
# Default (8B, 16 KiB) and 8H (4 KiB) profiles of the shared board.
verilator --lint-only -Wall --top-module scelbi_8b $SRCS
verilator --lint-only -Wall -GMEM_BYTES=4096 --top-module scelbi_8b $SRCS
echo "SCELBI shared board strict lint passed (16 KiB and 4 KiB profiles)"
