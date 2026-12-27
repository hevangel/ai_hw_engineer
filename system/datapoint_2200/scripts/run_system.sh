#!/bin/sh
# Build the simulator if needed and serve the panel. Arguments go to host/server.py
# (--port, --bind, --tape IMAGE).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
BIN="$SYSTEM/work/obj/Vdatapoint_2200_top"
if [ ! -x "$BIN" ] || [ -n "$(find "$SYSTEM/src" "$SYSTEM/host/simulator.cpp" -newer "$BIN" | head -1)" ]; then
    sh "$SYSTEM/scripts/build.sh"
fi
exec python3 "$SYSTEM/host/server.py" "$@"
