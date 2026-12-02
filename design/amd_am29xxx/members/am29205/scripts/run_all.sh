#!/usr/bin/env sh
set -eu
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
DES="$ROOT/design/amd_am29xxx/members/am29205"
M000="$ROOT/design/amd_am29xxx/members/am29000"
M030="$ROOT/design/amd_am29xxx/members/am29030"
M200="$ROOT/design/amd_am29xxx/members/am29200"

echo "=== am29205: lint ==="
verilator --lint-only -Wall --Wno-DECLFILENAME --top-module amd_am29205 \
  "$M000/src/amd_am29000_pkg.sv" \
  "$M000/src/amd_am29000_alu.sv" \
  "$M000/src/amd_am29000_mmu.sv" \
  "$M000/src/amd_am29000_btc.sv" \
  "$M000/src/amd_am29000.sv" \
  "$M030/src/amd_am29030_jtag.sv" \
  "$M200/src/amd_am29200_periph.sv" \
  "$M200/src/amd_am29200.sv" \
  "$DES/src/amd_am29205.sv"

echo "=== am29205: sim ==="
sh "$DES/scripts/run_sim.sh"

echo "=== am29205: synth ==="
sh "$DES/scripts/run_synth.sh"

echo "=== am29205: formal ==="
sh "$DES/scripts/run_formal.sh"

echo "=== am29205: all gates passed ==="
