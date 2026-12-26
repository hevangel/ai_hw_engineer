#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
SRC="$DESIGN_DIR/src"

verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
    --top-module intel_8048_core "$SRC/intel_8048_core.sv"
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
    -GROM_BYTES=2048 -GRAM_BYTES=128 --top-module intel_8048_core "$SRC/intel_8048_core.sv"
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
    -GEXT_ROM=1 --top-module intel_8048_core "$SRC/intel_8048_core.sv"
echo "=== Intel 8048 / 8049 / 8035 Verilator lint PASSED ==="
