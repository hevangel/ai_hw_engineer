#!/bin/sh
# Build the model, assemble the demonstration and serve the front panel on
# http://127.0.0.1:8099/ (PDP10_PORT overrides the port).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
[ -x "$SYSTEM/work/obj/Vpdp10_am29xx" ] || sh "$SYSTEM/scripts/build_sim.sh"
python3 "$SYSTEM/scripts/pdp10asm.py" "$SYSTEM/tests/demo.s" "$SYSTEM/work/demo.img"
exec python3 "$SYSTEM/host/server.py"
