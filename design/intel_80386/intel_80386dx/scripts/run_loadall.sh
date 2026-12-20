#!/bin/sh
# Directed LOADALL (0F 07) bench: tb/tb_loadall.cpp on the core.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
D=$(dirname "$SCRIPT_DIR")
OUT=$D/work/loadall
X87=$D/../../intel_8087/src
mkdir -p "$OUT"
verilator --cc --exe --build -O2 -j 0 -Wno-fatal -Wno-lint --top-module i386_sys -I"$D/src" -I"$X87" \
  -Mdir "$OUT" -o tb_loadall \
  "$D/src/intel_80386_pkg.sv" "$D/src/intel_80386_decode.sv" "$D/src/intel_80386_divider.sv" \
  "$D/src/intel_80386_core.sv" "$X87/intel_8087_alu.sv" "$X87/intel_8087_trans.sv" "$X87/intel_8087.sv" "$D/../../intel_80387/intel_80387dx/src/intel_80387_cpi.sv" \
  "$D/tb/i386_sys.sv" "$D/tb/tb_loadall.cpp" > "$OUT/build.log" 2>&1 || { tail -30 "$OUT/build.log"; exit 1; }
"$OUT/tb_loadall"
