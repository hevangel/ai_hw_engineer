#!/usr/bin/env bash
# Generic Yosys synthesis of the Cyrix modules and device tops.
#
# The device tops need Yosys 0.69 or newer (CYRIX_YOSYS), which the shared 386
# sources require. The shared CPU cores are read as black boxes: their full
# synthesis did not finish within two hours under the WebAssembly Yosys 0.69,
# so this checks everything around them, not the cores themselves.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)
cd "$root"
yosys=${CYRIX_YOSYS:-yosys}
i386=design/intel_80386/intel_80386dx/src
x87=design/intel_8087/src
cyrix=design/cyrix_cx486
m05="$cyrix/common/src/cyrix_cx486_config.sv $cyrix/common/src/cyrix_cx486_cache.sv \
$cyrix/common/src/cyrix_cx486_m05.sv"

synth() { # top, read commands
    echo "=== Synthesizing $1 ==="
    out=$("$yosys" -p "$2; hierarchy -check -top $1; synth -noshare -flatten -top $1; \
        check -assert; stat" 2>&1) || { echo "$out" | tail -20; exit 1; }
    echo "$out" | grep -E "Number of cells|[0-9]+ cells$" | tail -1 || true
}

for top in cyrix_cx486_config cyrix_cx486_cache cyrix_cx486_m05; do
    synth "$top" "read_verilog -sv $m05"
done

version=$("$yosys" -V | sed -E 's/^Yosys ([0-9]+)\.([0-9]+).*/\1 \2/')
read -r major minor <<< "$version"
if ((major == 0 && minor < 69)); then
    echo "SKIPPED: device tops need Yosys 0.69 or newer (set CYRIX_YOSYS)"
    echo "PASS: synthesis of the Cyrix modules only"
    exit 0
fi

# 386-pin members: the integer core is the black box.
core="read_verilog -sv -I$i386 $i386/intel_80386_pkg.sv; \
read_verilog -sv -lib -I$i386 $i386/intel_80386_core.sv; \
read_verilog -sv -I$i386 $i386/intel_80386_pfq.sv"
synth cyrix_cx486dlc "$core $i386/intel_80386dx_bus.sv $m05 $cyrix/cyrix_cx486dlc/src/cyrix_cx486dlc.sv"
synth cyrix_cx486slc "$core $i386/intel_80386sx_bus.sv $m05 $cyrix/cyrix_cx486slc/src/cyrix_cx486slc.sv"

# DX: the i486 reference (core, x87 and cache) is the black box.
synth cyrix_cx486dx "read_verilog -sv -I$i386 -I$x87 $i386/intel_80386_pkg.sv; \
read_verilog -sv -lib -I$i386 -I$x87 design/i486_reference/src/i486_reference.sv; \
read_verilog -sv $cyrix/common/src/cyrix_cx486_config.sv $cyrix/cyrix_cx486dx/src/cyrix_cx486dx.sv"
echo "PASS: synthesis of the Cyrix modules and device tops (CPU cores black-boxed)"
