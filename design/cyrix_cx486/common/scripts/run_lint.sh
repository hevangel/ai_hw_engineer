#!/usr/bin/env bash
# Verilator -Wall lint of the Cx486SLC, Cx486DLC and Cx486DX device tops.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)
cd "$root"
i386=design/intel_80386/intel_80386dx/src
cyrix=design/cyrix_cx486
x87=design/intel_8087/src
cpu486=design/i486_reference/src
m05=("$i386"/intel_80386_{pkg,decode,divider,core,pfq}.sv
    "$cyrix"/common/src/cyrix_cx486_{config,cache,m05}.sv)

verilator --lint-only -Wall -I"$i386" --top-module cyrix_cx486dlc "${m05[@]}" \
    "$i386/intel_80386dx_bus.sv" "$cyrix/cyrix_cx486dlc/src/cyrix_cx486dlc.sv"
verilator --lint-only -Wall -I"$i386" --top-module cyrix_cx486slc "${m05[@]}" \
    "$i386/intel_80386sx_bus.sv" "$cyrix/cyrix_cx486slc/src/cyrix_cx486slc.sv"
# The DX tops wrap the i486 reference and its integrated x87.
dx=("$i386"/intel_80386_{pkg,decode,divider,core}.sv
    "$x87"/intel_8087{,_alu,_trans}.sv
    design/intel_80387/intel_80387dx/src/intel_80387_cpi.sv
    "$cpu486"/i486_reference{,_cache,_cache_controller,_bus32}.sv
    "$cyrix"/common/src/cyrix_cx486_config.sv
    "$cyrix"/cyrix_cx486dx/src/cyrix_cx486dx{,_native32}.sv)
for top in cyrix_cx486dx cyrix_cx486dx_native32; do
    verilator --lint-only -Wall -I"$i386" -I"$x87" --top-module "$top" "${dx[@]}"
done
echo "PASS: verilator -Wall lint (Cx486SLC, Cx486DLC, Cx486DX)"
