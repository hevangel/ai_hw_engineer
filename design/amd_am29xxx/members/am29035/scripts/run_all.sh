#!/usr/bin/env sh
set -eu
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
DES="$ROOT/design/amd_am29xxx/members/am29035"
M000="$ROOT/design/amd_am29xxx/members/am29000"
M030="$ROOT/design/amd_am29xxx/members/am29030"

echo "=== am29035: lint ==="
verilator --lint-only -Wall --Wno-DECLFILENAME --top-module amd_am29035 \
  "$M000/src/amd_am29000_pkg.sv" \
  "$M000/src/amd_am29000_alu.sv" \
  "$M000/src/amd_am29000_mmu.sv" \
  "$M000/src/amd_am29000_btc.sv" \
  "$M000/src/amd_am29000.sv" \
  "$M030/src/amd_am29030_icache.sv" \
  "$M030/src/amd_am29030_jtag.sv" \
  "$M030/src/amd_am29030.sv" \
  "$DES/src/amd_am29035.sv" \


echo "=== am29035: sim ==="
sh "$DES/scripts/run_sim.sh"

echo "=== am29035: synth ==="
sh "$DES/scripts/run_synth.sh"

echo "=== am29035: formal ==="
sh "$DES/scripts/run_formal.sh"

echo "=== am29035: all gates passed ==="
