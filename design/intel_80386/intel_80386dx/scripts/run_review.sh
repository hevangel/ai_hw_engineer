#!/bin/sh
# Directed pin-level regression bench for the 386DX and 386SX tops
# (task IRET/NMI, BS16# lanes, TF over REP, LOCK#/HOLD, shutdown/NMI,
# BUSY# interruptible waits, TR6/TR7, CR0.ET, TSS-in-LDT, 286 TSS EFLAGS).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
D=$(dirname "$SCRIPT_DIR")
OUT_DX=$D/work/review_dx
OUT_SX=$D/work/review_sx
mkdir -p "$OUT_DX" "$OUT_SX"

CORE="$D/src/intel_80386_pkg.sv $D/src/intel_80386_decode.sv $D/src/intel_80386_divider.sv $D/src/intel_80386_core.sv $D/src/intel_80386_pfq.sv"

verilator --cc --exe --build -O2 -j 0 -Wno-fatal -Wno-lint --top-module intel_80386dx \
  -I"$D/src" -Mdir "$OUT_DX" -o tb_review_dx \
  $CORE "$D/src/intel_80386dx_bus.sv" "$D/src/intel_80386dx.sv" \
  "$D/tb/tb_review.cpp" > "$OUT_DX/build.log" 2>&1 || { tail -30 "$OUT_DX/build.log"; exit 1; }
"$OUT_DX/tb_review_dx"

verilator --cc --exe --build -O2 -j 0 -Wno-fatal -Wno-lint --top-module intel_80386sx \
  -I"$D/src" -CFLAGS "-DBUS_SX" -Mdir "$OUT_SX" -o tb_review_sx \
  $CORE "$D/src/intel_80386sx_bus.sv" "$D/../intel_80386sx/src/intel_80386sx.sv" \
  "$D/tb/tb_review.cpp" > "$OUT_SX/build.log" 2>&1 || { tail -30 "$OUT_SX/build.log"; exit 1; }
"$OUT_SX/tb_review_sx"
