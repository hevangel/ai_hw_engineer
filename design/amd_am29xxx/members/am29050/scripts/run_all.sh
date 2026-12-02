#!/usr/bin/env sh
set -eu
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
DES="$ROOT/design/amd_am29xxx/members/am29050"
M000="$ROOT/design/amd_am29xxx/members/am29000"

echo "=== am29050: lint ==="
verilator --lint-only -Wall --Wno-DECLFILENAME --top-module amd_am29050   "$M000/src/amd_am29000_pkg.sv"   "$M000/src/amd_am29000_alu.sv"   "$M000/src/amd_am29000_mmu.sv"   "$DES/src/amd_am29050_btc.sv"   "$DES/src/amd_am29050_fpu.sv"   "$DES/src/amd_am29050.sv"

echo "=== am29050: formal ==="
sh "$DES/scripts/run_formal.sh"

echo "=== am29050: sim ==="
sh "$DES/scripts/run_sim.sh"

echo "=== am29050: synth ==="
sh "$DES/scripts/run_synth.sh"

echo "=== am29050: all gates passed ==="
