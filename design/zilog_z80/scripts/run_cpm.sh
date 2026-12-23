#!/bin/sh
# Run a CP/M-80 .com image on the Z80 core through the BDOS harness.
#
# Usage: sh design/zilog_z80/scripts/run_cpm.sh [image [max_instructions [expected text]]]
#
# The default is the preliminary exerciser. Images live in the ignored work/cpm
# directory; references/README.md says where they come from, and check_image.sh
# accepts only the recorded hashes. Set SKIP_BUILD=1 to reuse the last build.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/cpm"
OBJ_DIR="$WORK_DIR/obj_dir"
VERILATOR=${VERILATOR:-verilator}

mkdir -p "$WORK_DIR"

IMAGE=${1:-"$WORK_DIR/prelim.com"}
LIMIT=${2:-2000000}
if [ "$#" -eq 0 ]; then EXPECT="Preliminary tests complete"; else EXPECT=${3:-}; fi

sh "$SCRIPT_DIR/check_image.sh" "$IMAGE"

if [ "${SKIP_BUILD:-0}" != "1" ]; then
  "$VERILATOR" \
      --cc --exe --build -j 0 -O3 \
      --top-module zilog_z80 \
      --Mdir "$OBJ_DIR" \
      -I"$DESIGN_DIR/src" \
      -CFLAGS -O3 -MAKEFLAGS OPT_FAST=-O3 \
      "$DESIGN_DIR/src/zilog_z80_alu.sv" \
      "$DESIGN_DIR/src/zilog_z80.sv" \
      "$DESIGN_DIR/tb/cpm_harness.cpp" \
      -o cpm_harness > "$WORK_DIR/build.log" 2>&1 ||
      { tail -n 30 "$WORK_DIR/build.log" >&2; exit 1; }
fi

"$OBJ_DIR/cpm_harness" "$IMAGE" "$LIMIT" "$EXPECT"
