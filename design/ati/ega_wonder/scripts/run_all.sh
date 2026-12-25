#!/bin/sh
# ATI EGA Wonder gate array, complete flow: lint, formal, synthesis, RTL
# co-simulation library, then every ROM/software check with the RTL as the
# card. Exits nonzero on the first failure.
# usage: scripts/run_all.sh [WORK_DIR]
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
export EGAW_WORK_DIR=${1:-$(dirname "$HERE")/work}
start=$(date +%s)
sh "$HERE/run_lint.sh"
sh "$HERE/run_formal.sh"
sh "$HERE/run_synth.sh"
sh "$HERE/build_cosim.sh"
EGAW_CARD=rtl EGAW_RTL_LIB=$EGAW_WORK_DIR/cosim/libegaw.so sh "$HERE/run_checks.sh" "$EGAW_WORK_DIR"
echo "PASS: ati_egaw_gate complete flow in $(( $(date +%s) - start )) s"
