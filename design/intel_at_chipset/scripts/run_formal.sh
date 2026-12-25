#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
FAM_DIR=$(dirname "$SCRIPT_DIR")
mkdir -p "$FAM_DIR/intel_82230/work/formal" "$FAM_DIR/intel_82231/work/formal"

(cd "$FAM_DIR/intel_82230/formal" && sby --prefix "$FAM_DIR/intel_82230/work/formal/intel_82230" -f intel_82230.sby)
(cd "$FAM_DIR/intel_82231/formal" && sby --prefix "$FAM_DIR/intel_82231/work/formal/intel_82231" -f intel_82231.sby)
echo "=== All Intel 82230 / 82231 formal proofs PASSED ==="
