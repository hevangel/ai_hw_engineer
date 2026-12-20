#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$SCRIPT_DIR/../../am29332/scripts/run_all.sh"
echo '=== Am29C332 qualification (shared Am29332 suite) PASSED ==='
