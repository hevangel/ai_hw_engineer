#!/bin/sh
# Native pin-level flow: generate expected sequence + ledger, run the directed
# pin test and native SCELBAL (functional-core trace, ring pointer included).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$ROOT/build"
verilator --lint-only -Wall --top-module intel_8008_native \
  "$ROOT/src/intel_8008.sv" "$ROOT/src/intel_8008_native.sv"
python3 "$ROOT/scripts/gen_native.py" "$ROOT/build/native"
verilator --binary --timing -Wno-fatal --top-module tb_native \
  --Mdir "$ROOT/build/obj_native" "$ROOT/src/intel_8008.sv" \
  "$ROOT/src/intel_8008_native.sv" "$ROOT/tb/tb_native.sv" \
  >"$ROOT/build/native_build.log"
(cd "$ROOT/../../.." && "$ROOT/build/obj_native/Vtb_native")
python3 "$ROOT/scripts/make_scelbal_vectors.py" "$ROOT/build"
verilator --binary --timing -Wno-fatal --top-module tb_native_scelbal \
  --Mdir "$ROOT/build/obj_native_scelbal" "$ROOT/src/intel_8008.sv" \
  "$ROOT/src/intel_8008_native.sv" "$ROOT/tb/tb_native_scelbal.sv" \
  >"$ROOT/build/native_scelbal_build.log"
(cd "$ROOT/../../.." && "$ROOT/build/obj_native_scelbal/Vtb_native_scelbal")

# SIM8-01 style address path: intel_3205 decodes S0-S2, intel_3404 latches the
# low/high address and cycle code; the same 200,000-instruction trace passes.
REPO="$ROOT/.."
verilator --binary --timing -Wno-fatal --top-module tb_native_scelbal -GUSE_SIM8=1 \
  --Mdir "$ROOT/build/obj_native_sim8" "$ROOT/src/intel_8008.sv" \
  "$ROOT/src/intel_8008_native.sv" "$REPO/intel_3205/src/intel_3205.sv" \
  "$REPO/intel_3404/src/intel_3404.sv" "$ROOT/tb/tb_native_scelbal.sv" \
  >"$ROOT/build/native_sim8_build.log"
(cd "$ROOT/../../.." && "$ROOT/build/obj_native_sim8/Vtb_native_scelbal")
