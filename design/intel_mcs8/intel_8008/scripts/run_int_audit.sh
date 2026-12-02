#!/bin/sh
# Interrupt/reset audit of the native pin-level top (tb/tb_int_audit.sv).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$ROOT/build"
verilator --binary --timing -Wno-fatal --top-module tb_int_audit \
  --Mdir "$ROOT/build/obj_int" "$ROOT/src/intel_8008.sv" \
  "$ROOT/src/intel_8008_native.sv" "$ROOT/tb/tb_int_audit.sv" >"$ROOT/build/int_build.log"
"$ROOT/build/obj_int/Vtb_int_audit"
