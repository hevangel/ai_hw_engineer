#!/bin/sh
set -e
DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
verilator --lint-only -Wall -I"$DIR/src" "$DIR/src/rca_1802.sv"
echo "=== RCA 1802 Verilator lint PASSED ==="
