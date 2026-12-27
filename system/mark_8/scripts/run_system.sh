#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$SYSTEM/scripts/build_panel.sh"
export MARK8_SIMULATOR="$SYSTEM/build/obj_panel/Vmark8"
# Inside the container the server must bind the container interface for the
# -p port mapping to reach it; exposure is gated by the host-side -p address
# (the documented command maps 127.0.0.1 only).
export MARK8_HOST="${MARK8_HOST:-0.0.0.0}"
exec python3 "$SYSTEM/host/server.py"
