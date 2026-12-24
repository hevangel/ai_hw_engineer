#!/usr/bin/env bash
# Generic Yosys synthesis of the Cyrix 5x86 modules and device top. It needs
# Yosys 0.69 or newer (CYRIX_YOSYS), which the shared 386 sources require.
#
# Yosys cannot parse the shared pipeline, so only its port list is read, as a
# black box. The the cache is synthesized with
# 4 sets instead of 256, so this checks the 5x86's own logic, not the core or
# the size of the cache RAM.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.."
member=design/cyrix_cx5x86/cyrix_cx5x86
yosys=${CYRIX_YOSYS:-yosys}
i386=design/intel_80386/intel_80386dx/src
x87=design/intel_8087/src
pipeline=design/intel_80486dx/src

synth() { # top, read commands
    echo "=== Synthesizing $1 ==="
    out=$("$yosys" -p "$2; hierarchy -check -top $1; synth -noshare -flatten -top $1; \
        check -assert; stat" 2>&1) || { echo "$out" | tail -20; exit 1; }
    echo "$out" | grep -E "Number of cells|[0-9]+ cells$" | tail -1 || true
}

for module in config bpu prefetch; do
    synth "cyrix_cx5x86_$module" "read_verilog -sv $member/src/cyrix_cx5x86_$module.sv"
done
synth cyrix_cx5x86_l1 "read_verilog -sv $member/src/cyrix_cx5x86_l1.sv; chparam -set SET_BITS 2 cyrix_cx5x86_l1"
synth intel_80486dx_write_buffer "read_verilog -sv $pipeline/intel_80486dx_write_buffer.sv; \
    chparam -set LOAD_BYPASS 1 intel_80486dx_write_buffer"

version=$("$yosys" -V | sed -E 's/^Yosys ([0-9]+)\.([0-9]+).*/\1 \2/')
read -r major minor <<< "$version"
if ((major == 0 && minor < 69)); then
    echo "SKIPPED: the device top needs Yosys 0.69 or newer (set CYRIX_YOSYS)"
    echo "PASS: synthesis of the Cyrix 5x86 modules only"
    exit 0
fi

stub=$(mktemp -p . cx5x86_stub_XXXXXX.sv)    # WASM Yosys cannot see /tmp
trap 'rm -f "$stub"' EXIT
{ sed -n '/^module intel_80486dx\b/,/^);/p' "$pipeline/intel_80486dx.sv"; echo endmodule; } > "$stub"
synth cyrix_cx5x86 "read_verilog -sv -I$i386 $i386/intel_80386_pkg.sv; read_verilog -sv -lib -I$i386 $stub; \
read_verilog -sv -I$i386 $pipeline/intel_80486dx_page_walk.sv $member/src/cyrix_cx5x86_config.sv \
$member/src/cyrix_cx5x86_l1.sv $member/src/cyrix_cx5x86.sv; chparam -set SET_BITS 2 cyrix_cx5x86_l1"
echo "PASS: synthesis of the Cyrix 5x86 modules and device top (pipeline black-boxed)"
