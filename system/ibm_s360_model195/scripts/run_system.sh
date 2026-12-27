#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ ! -x "$SYSTEM/work/obj/Vibm_s360_model195" ]; then
    sh "$SYSTEM/scripts/build.sh"
fi
exec python3 "$SYSTEM/host/server.py"
