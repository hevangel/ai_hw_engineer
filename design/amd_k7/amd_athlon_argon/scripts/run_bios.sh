#!/usr/bin/env bash
# Real software: video BIOSes set themselves up and serve INT 10h, compared with Unicorn after each instruction.
#   VGABIOS="/path/one.bin /path/two.bin" scripts/run_bios.sh
# Default: vgabios.bin (package vgabios, 16-bit code) and vgabios-isavga.bin (package seabios, 32-bit operands), as far as they are installed.
# The images are LGPL and are not part of this repository. LIMIT: instructions of the second kind, which first adds up all its bytes.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
python_packages
[ -x work/l1/Vtb_l1 ] || COUNT=1 PART=rm-rules scripts/run_sim.sh
VGABIOS=${VGABIOS:-/usr/share/vgabios/vgabios.bin /usr/share/seabios/vgabios-isavga.bin}
list=
for f in $VGABIOS; do [ ! -r "$f" ] || list="$list$f
"; done
[ -n "$list" ] || { echo "no video BIOS found; set VGABIOS" >&2; exit 1; }
export PYTHON
printf '%s' "$list" | xargs -P "$JOBS" -I{} "$PYTHON" tb/test_bios.py work/l1/Vtb_l1 {} "${LIMIT:-300000}"
