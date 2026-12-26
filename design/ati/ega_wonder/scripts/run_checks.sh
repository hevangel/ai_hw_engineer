#!/bin/sh
# Run every ATI EGA Wonder research check against ATI's own software.
# usage: scripts/run_checks.sh [WORK_DIR]   (default: design/ati/ega_wonder/work, ignored)
# Needs python3 with unicorn==2.1.4 (for example `uv run --with unicorn==2.1.4`)
# and Info-ZIP unzip. Inputs are copyrighted and stay in WORK_DIR.
set -e
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN=$(dirname "$HERE")
WORK=${1:-$DESIGN/work}
PY=${PYTHON:-python3}
mkdir -p "$WORK"
echo "== inputs"
"$PY" "$HERE/get_inputs.py" "$WORK"
"$PY" "$DESIGN/../graphics_solution/scripts/get_inputs.py" "$WORK/gs"
ROM=$WORK/inputs/rom403.bin
echo "== SoftSense: GSDEMO1, SMS ENAB/DISAB"
"$PY" "$HERE/check_softsense.py" "$ROM" "$WORK/gs/inputs/ati_disk/GSDEMO1.COM" \
    "$WORK/softsense.log" "$WORK/inputs/sms/SMS.COM"
echo "== directed CGA/MDA/Hercules tests"
"$PY" "$HERE/check_directed.py" "$ROM" "$WORK/directed"
echo "== extended modes per monitor vs manual"
"$PY" "$HERE/check_modes.py" "$ROM"
echo "PASS: all ATI EGA Wonder checks"
