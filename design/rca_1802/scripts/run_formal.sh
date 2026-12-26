#!/bin/sh
set -e
DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$DIR/work/formal"
(cd "$DIR/formal" && sby -f rca_1802.sby --prefix "$DIR/work/formal/rca_1802")
echo "=== RCA 1802 formal proofs PASSED ==="
