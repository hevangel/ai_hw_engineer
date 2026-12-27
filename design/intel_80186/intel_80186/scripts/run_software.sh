#!/bin/sh
# Run unchanged Microsoft MS-DOS 1.25 DEBUG.COM on native Intel 80186 pins.
set -eu
export CCACHE_DISABLE=1
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
OUT="$DESIGN_DIR/work/chip_build"
DEBUG_COM="$DESIGN_DIR/work/software/DEBUG.COM"

if [ ! -s "$DEBUG_COM" ]; then
    python3 "$SCRIPT_DIR/prepare_software.py"
fi
if [ ! -x "$OUT/runner" ]; then
    sh "$SCRIPT_DIR/run_peripherals.sh"
fi

mkdir -p "$DESIGN_DIR/work/software"
cd "$DESIGN_DIR/work/software"
echo "== running Microsoft MS-DOS 1.25 DEBUG.COM on native 80186 pins =="
"$OUT/runner" --dos "$DEBUG_COM"
echo "=== Intel 80186 real-software regression PASSED ==="
