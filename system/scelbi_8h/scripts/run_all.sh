#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
sh "$SYSTEM/scripts/run_lint.sh"
sh "$SYSTEM/scripts/run_sim.sh"
python3 "$SYSTEM/scripts/test_backend.py"
# The board RTL is shared with the 8B profile; its full suite (lint,
# SCELBAL calculator, LET forms, Shooting Stars, paper tape, oracle
# comparison, HTTP backend) must still pass unchanged.
sh "$ROOT/system/scelbi_8b/scripts/run_all.sh"
echo "SCELBI 8H complete flow passed (8H regressions + 8B suite)"
