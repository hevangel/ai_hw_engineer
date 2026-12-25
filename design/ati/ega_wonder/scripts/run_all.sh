#!/bin/sh
# ATI EGA Wonder complete flow: lint, formal (gate array), synthesis (gate
# array and card top), co-simulation libraries, every ROM/software check
# with the gate-array RTL as the card, then frame checks on the full RTL card
# (gate array + IBM EGA model + ATI ROM). Exits nonzero on the first failure.
# usage: scripts/run_all.sh [WORK_DIR]
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
export EGAW_WORK_DIR=${1:-$(dirname "$HERE")/work}
start=$(date +%s)
sh "$HERE/run_lint.sh"
sh "$HERE/run_formal.sh"
sh "$HERE/run_synth.sh"
"${PYTHON:-python3}" "$HERE/get_inputs.py" "$EGAW_WORK_DIR" >/dev/null
sh "$HERE/build_cosim.sh"
EGAW_CARD=rtl EGAW_RTL_LIB=$EGAW_WORK_DIR/cosim/libegaw.so sh "$HERE/run_checks.sh" "$EGAW_WORK_DIR"
echo "== full-card frame checks (RTL: gate array + IBM EGA model + ATI ROM)"
EGAW_CARD_LIB=$EGAW_WORK_DIR/cosim/libegaw_card.so "${PYTHON:-python3}" "$HERE/check_frames.py" \
    "$EGAW_WORK_DIR/inputs/rom403.bin" "$EGAW_WORK_DIR/frames"
echo "== the 64 ROM/software checks on the full RTL card"
EGAW_CARD=full EGAW_CARD_LIB=$EGAW_WORK_DIR/cosim/libegaw_card.so sh "$HERE/run_checks.sh" "$EGAW_WORK_DIR"
echo "PASS: ATI EGA Wonder complete flow in $(( $(date +%s) - start )) s"
