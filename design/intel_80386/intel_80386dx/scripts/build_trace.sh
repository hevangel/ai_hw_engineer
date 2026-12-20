#!/bin/sh
# Build the Verilator lockstep trace bench (tb/tb_trace.cpp).
#   build_trace.sh [core|dx|sx]
# core: the execution core on its transaction port; dx/sx: the chip top with
# the 386 DX / 386 SX bus unit and a pin-level memory model. Each is built
# into tb/i386_sys.sv with an 80387 (design/intel_8087, VARIANT 2).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
V=${1:-core}
OUT=${I386_TRACE_BUILD_DIR:-$DESIGN_DIR/work/trace_$V}
SRC="$DESIGN_DIR/src/intel_80386_pkg.sv $DESIGN_DIR/src/intel_80386_decode.sv $DESIGN_DIR/src/intel_80386_divider.sv $DESIGN_DIR/src/intel_80386_core.sv"
X87=$DESIGN_DIR/../../intel_8087/src
SRC="$SRC $X87/intel_8087_alu.sv $X87/intel_8087_trans.sv $X87/intel_8087.sv $DESIGN_DIR/../../intel_80387/intel_80387dx/src/intel_80387_cpi.sv"
TOP=i386_sys
case $V in
  core) DEF= ;;
  dx) DEF=-DBUS_DX; SRC="$SRC $DESIGN_DIR/src/intel_80386_pfq.sv $DESIGN_DIR/src/intel_80386dx_bus.sv $DESIGN_DIR/src/intel_80386dx.sv" ;;
  sx) DEF=-DBUS_SX; SRC="$SRC $DESIGN_DIR/src/intel_80386_pfq.sv $DESIGN_DIR/src/intel_80386sx_bus.sv $DESIGN_DIR/../intel_80386sx/src/intel_80386sx.sv $DESIGN_DIR/../../intel_80387/intel_80387sx/src/intel_80387sx.sv" ;;
  *) echo "unknown variant $V" >&2; exit 2 ;;
esac
mkdir -p "$OUT"
echo "=== Building $TOP trace bench in $OUT ==="
verilator --cc --exe --build -O3 ${I386_VFLAGS:-} -j 0 -Wno-fatal -Wno-lint --public-flat-rw --top-module $TOP \
  -I"$DESIGN_DIR/src" -I"$X87" $(echo $DEF | sed 's/-D/+define+/') -Mdir "$OUT" -o tb_trace -CFLAGS "-O2 $DEF" \
  $SRC "$DESIGN_DIR/tb/i386_sys.sv" "$DESIGN_DIR/tb/tb_trace.cpp" > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; exit 1; }
echo "=== Built $OUT/tb_trace ==="
