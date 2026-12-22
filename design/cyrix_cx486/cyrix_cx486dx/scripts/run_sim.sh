#!/usr/bin/env bash
# Lint and simulate the Cx486DX transaction and pin-level tops.
set -euo pipefail
cd "$(dirname "$0")/../../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
member=cyrix_cx486/cyrix_cx486dx
shared=intel_80386/intel_80386dx/src
i486=i486_reference/src
x87=intel_8087/src
cpi=intel_80387/intel_80387dx/src

as --32 "$member/tb/dx_program.s" -o "$build/dx.o"
ld -m elf_i386 -Ttext=0 "$build/dx.o" -o "$build/dx.elf"
objcopy -O binary -j .text "$build/dx.elf" "$build/dx.bin"
od -An -v -tx1 -w1 "$build/dx.bin" > "$build/dx.hex"

for top in tb_cx486dx tb_cx486dx_native32; do
    verilator --binary --timing --assert -j 4 --top-module "$top" \
        -I"$shared" -I"$x87" --Mdir "$build/$top" \
        "$shared"/intel_80386_{pkg,decode,divider,core}.sv \
        "$x87"/intel_8087{,_alu,_trans}.sv "$cpi/intel_80387_cpi.sv" \
        "$i486"/i486_reference{,_cache,_cache_controller,_bus32}.sv \
        cyrix_cx486/common/src/cyrix_cx486_config.sv \
        "$member"/src/cyrix_cx486dx{,_native32}.sv "$member/tb/$top.sv" \
        > "$build/$top.log" 2>&1 || { cat "$build/$top.log"; exit 1; }
    "$build/$top/V$top" "+rom=$build/dx.hex"
done
