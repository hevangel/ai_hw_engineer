#!/bin/sh
# Build (if needed) and launch the IBM System/360 Model 30 web front panel & host media bridge.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ ! -x "$SYSTEM/work/obj/Vibm_s360_model30" ]; then
    sh "$SYSTEM/scripts/build.sh"
fi
exec python3 "$SYSTEM/host/server.py"
