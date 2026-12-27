#!/bin/sh
# Stage the MCM/70 media (ROMs and cassette images) into the git-ignored
# media/ folder. Nothing staged here is redistributed with the repository.
#
# Usage:
#   sh scripts/fetch_media.sh [MCM70E_DIR]
#
# MCM70E_DIR is an unpacked MCM70E package directory (see
# museum.eecs.yorku.ca/mcm70e). It should contain ROM6k, ROMs0-C and a
# Tapes/ directory with empty.tp, utils.tp and demo.tp. Without an argument
# the script looks at $MCM70E_DIR.
#
# ROM licensing: the MCM70E license says ROM6k and ROMs0-C can be neither
# modified nor sold separately. They are copied verbatim.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
MEDIA=$SYSTEM/media
SRC=${1:-${MCM70E_DIR:-}}

if [ -z "$SRC" ]; then
    echo "ERROR: give the unpacked MCM70E directory: sh scripts/fetch_media.sh /path/to/mcm70E" >&2
    exit 1
fi
if [ ! -f "$SRC/ROM6k" ] || [ ! -f "$SRC/ROMs0-C" ]; then
    echo "ERROR: $SRC does not contain ROM6k and ROMs0-C" >&2
    exit 1
fi

mkdir -p "$MEDIA"
cp "$SRC/ROM6k" "$MEDIA/ROM6k.hex"
cp "$SRC/ROMs0-C" "$MEDIA/ROMs0-C.hex"
for tape in empty utils demo; do
    if [ -f "$SRC/Tapes/$tape.tp" ]; then
        cp "$SRC/Tapes/$tape.tp" "$MEDIA/$tape.tp"
    else
        echo "WARNING: $SRC/Tapes/$tape.tp not found" >&2
    fi
done

sha256sum "$MEDIA"/* 2>/dev/null || true
echo "Media staged in $MEDIA (git-ignored)."
