#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
shared=design/intel_80386/intel_80386dx/src
i486=design/i486_reference/src
x87=design/intel_8087/src
cpi=design/intel_80387/intel_80387dx/src
amd=design/amd_am486/amd_am486dx

verilator --binary --timing --assert -Wall -j 2 --top-module tb_am486dx_native32 \
    -I"$shared" -I"$x87" --Mdir "$build" \
    "$shared"/intel_80386_{pkg,decode,divider,core}.sv \
    "$x87"/intel_8087{,_alu,_trans}.sv "$cpi/intel_80387_cpi.sv" \
    "$i486"/i486_reference{,_cache,_cache_controller,_bus32}.sv \
    "$amd"/src/amd_am486dx{,_tap,_native32}.sv "$amd"/tb/tb_am486dx_native32.sv
"$build/Vtb_am486dx_native32"
