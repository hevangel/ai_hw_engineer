#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$ROOT/build"
verilator --binary --timing -Wno-fatal --top-module tb_top \
  --Mdir "$ROOT/build/obj_directed" "$ROOT/src/intel_8008.sv" "$ROOT/tb/tb_top.sv" \
  >"$ROOT/build/directed_build.log"
"$ROOT/build/obj_directed/Vtb_top"
python3 "$ROOT/scripts/make_scelbal_vectors.py" "$ROOT/build"
verilator --binary --timing -Wno-fatal --top-module tb_scelbal \
  --Mdir "$ROOT/build/obj_scelbal" "$ROOT/src/intel_8008.sv" "$ROOT/tb/tb_scelbal.sv" \
  >"$ROOT/build/scelbal_build.log"
(cd "$ROOT/../../.." && "$ROOT/build/obj_scelbal/Vtb_scelbal")

# Address-ring differential: independent manual-derived model (ref_ring.py)
# against the full architectural state, including all eight address registers.
python3 "$ROOT/scripts/ref_ring.py" scelbal
python3 "$ROOT/scripts/ref_ring.py" gen "$ROOT/build/ring"
PROGS=$(cat "$ROOT/build/ring/progs.txt")
verilator --binary --timing -Wno-fatal --top-module tb_ring -GPROGS="$PROGS" \
  --Mdir "$ROOT/build/obj_ring" "$ROOT/src/intel_8008.sv" "$ROOT/tb/tb_ring.sv" \
  >"$ROOT/build/ring_build.log"
(cd "$ROOT/../../.." && "$ROOT/build/obj_ring/Vtb_ring")

# Witness: the pre-fix RTL (separate PC plus eight stack slots) must FAIL the
# same differential on software-visible state (PC, pointer, registers, flags,
# I/O, HALT; slot contents masked because the legacy design has no ring). A passing legacy run means the test cannot see the bug.
verilator --binary --timing -Wno-fatal --top-module tb_ring -GPROGS="$PROGS" -GRING_SLOTS=0 \
  --Mdir "$ROOT/build/obj_ring_legacy" "$ROOT/tb/legacy/intel_8008_legacy_stack.sv" "$ROOT/tb/tb_ring.sv" \
  >"$ROOT/build/ring_legacy_build.log"
if (cd "$ROOT/../../.." && "$ROOT/build/obj_ring_legacy/Vtb_ring") >"$ROOT/build/ring_legacy.log" 2>&1; then
  echo "FAIL: legacy RTL passed the ring differential"; exit 1
fi
grep -E "MISMATCH|expected|actual" "$ROOT/build/ring_legacy.log" | head -3
echo "PASS: legacy stack RTL fails the ring differential (witness)"

# Generated 256-encoding ledger; fails if any encoding is never executed.
python3 "$ROOT/scripts/gen_opcode_ledger.py"

# Native pin-level top (issue #318 P1): generated pin-level expected sequence,
# native SCELBAL, SIM8-01 style address path, and RTL mutation controls.
sh "$ROOT/scripts/run_native.sh"
sh "$ROOT/scripts/run_native_mutants.sh"
