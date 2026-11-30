#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$SCRIPT_DIR/../../am29325/scripts/run_all.sh"
echo '=== Am29C325 qualification (shared Am29325 suite) PASSED ==='
