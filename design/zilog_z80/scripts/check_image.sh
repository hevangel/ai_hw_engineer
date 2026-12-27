#!/bin/sh
# Accept a software image only if references/README.md records its SHA-256.
#
# Usage: sh design/zilog_z80/scripts/check_image.sh <image>
set -eu

DESIGN_DIR=$(dirname "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)")
if [ ! -f "$1" ]; then
    echo "ERROR: $1 is missing. references/README.md says where to get it." >&2
    exit 1
fi
hash=$(sha256sum "$1" | cut -d ' ' -f 1)
if ! grep -q "$hash" "$DESIGN_DIR/references/README.md"; then
    echo "ERROR: $1 has SHA-256 $hash, which references/README.md does not record." >&2
    exit 1
fi
