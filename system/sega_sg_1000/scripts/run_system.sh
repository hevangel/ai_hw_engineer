#!/bin/sh
# Fetch the homebrew games, generate the diagnostic cartridge, build and serve
# the SG-1000 panel on port 8103 (SG1000_PORT).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
python3 "$SYSTEM/scripts/make_testrom.py"
python3 "$SYSTEM/scripts/fetch_software.py" || echo "Homebrew download failed; continuing with the diagnostic cartridge"
sh "$SYSTEM/scripts/build.sh"
exec python3 "$SYSTEM/host/server.py" "$@"
