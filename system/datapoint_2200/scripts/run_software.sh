#!/bin/sh
# Original Datapoint software on the RTL machine.
#
#   git clone https://github.com/MattisLind/dp2200 DIR      (commit 557786db)
#   DP2200_TAPES=DIR/tapes sh scripts/run_software.sh [names]
#
# Exit status 77 means the images are not available (skipped, not passed).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ -z "${DP2200_TAPES:-}" ]; then echo "Original software: SKIPPED, DP2200_TAPES is not set"; exit 77; fi
[ -x "$SYSTEM/work/obj/Vdatapoint_2200_top" ] || sh "$SYSTEM/scripts/build.sh"
exec python3 "$SYSTEM/tests/test_software.py" "$DP2200_TAPES" "$@"
