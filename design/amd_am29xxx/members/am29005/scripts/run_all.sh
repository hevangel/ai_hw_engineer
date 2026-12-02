#!/usr/bin/env sh
set -eu
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
DES="$ROOT/design/amd_am29xxx/members/am29005"
M000="$ROOT/design/amd_am29xxx/members/am29000"

echo "=== am29005: lint ==="
verilator --lint-only -Wall --Wno-DECLFILENAME --top-module amd_am29005   "$M000/src/amd_am29000_pkg.sv"   "$M000/src/amd_am29000_alu.sv"   "$M000/src/amd_am29000_mmu.sv"   "$M000/src/amd_am29000_btc.sv"   "$M000/src/amd_am29000.sv"   "$DES/src/amd_am29005.sv"

echo "=== am29005: formal ==="
sh "$DES/scripts/run_formal.sh"

echo "=== am29005: sim ==="
sh "$DES/scripts/run_sim.sh"

echo "=== am29005: synth ==="
sh "$DES/scripts/run_synth.sh"

echo "=== am29005: all gates passed ==="
