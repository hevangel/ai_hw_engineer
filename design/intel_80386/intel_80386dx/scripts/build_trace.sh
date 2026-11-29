#!/bin/sh
# Build the Verilator lockstep trace bench (tb/tb_trace.cpp).
#   build_trace.sh [core|dx|sx]
# core: the execution core on its transaction port; dx/sx: the chip top with
# the 386 DX / 386 SX bus unit and a pin-level memory model.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
V=${1:-core}
OUT=${I386_TRACE_BUILD_DIR:-$DESIGN_DIR/work/trace_$V}
SRC="$DESIGN_DIR/src/intel_80386_pkg.sv $DESIGN_DIR/src/intel_80386_decode.sv $DESIGN_DIR/src/intel_80386_divider.sv $DESIGN_DIR/src/intel_80386_core.sv"
case $V in
  core) TOP=intel_80386_core; DEF= ;;
  dx) TOP=intel_80386dx; DEF=-DBUS_DX; SRC="$SRC $DESIGN_DIR/src/intel_80386dx_bus.sv $DESIGN_DIR/src/intel_80386dx.sv" ;;
  sx) TOP=intel_80386sx; DEF=-DBUS_SX; SRC="$SRC $DESIGN_DIR/src/intel_80386sx_bus.sv $DESIGN_DIR/../intel_80386sx/src/intel_80386sx.sv" ;;
  *) echo "unknown variant $V" >&2; exit 2 ;;
esac
mkdir -p "$OUT"
echo "=== Building $TOP trace bench in $OUT ==="
verilator --cc --exe --build -O3 -j 0 -Wno-fatal -Wno-lint --public-flat-rw --top-module $TOP \
  -I"$DESIGN_DIR/src" -Mdir "$OUT" -o tb_trace -CFLAGS "-O2 $DEF" \
  $SRC "$DESIGN_DIR/tb/tb_trace.cpp" > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; exit 1; }
echo "=== Built $OUT/tb_trace ==="
