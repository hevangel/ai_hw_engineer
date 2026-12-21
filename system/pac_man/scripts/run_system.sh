#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
python3 "$SYSTEM/scripts/fetch_roms.py" "$@"
if ! sh "$SYSTEM/scripts/build.sh" --sim-only; then
    cat "$SYSTEM/work/build.log" >&2
    exit 1
fi
exec python3 "$SYSTEM/host/server.py"
