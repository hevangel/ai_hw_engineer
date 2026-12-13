#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
shared=../intel_80386/intel_80386dx/src
x87=../intel_8087/src
cpi=../intel_80387/intel_80387dx/src
sx=../intel_i486/intel_80486sx/src
amd=../amd_am486/amd_am486dx/src

as --32 tb/variant_program.s -o "$build_dir/variant.o"
ld -m elf_i386 -Ttext=0 "$build_dir/variant.o" -o "$build_dir/variant.elf"
objcopy -O binary -j .text "$build_dir/variant.elf" "$build_dir/variant.bin"
od -An -v -tx1 "$build_dir/variant.bin" > "$build_dir/variant.hex"
program_symbol() {
    nm -n "$build_dir/variant.elf" | awk -v name="$1" '$3 == name { print $1 }'
}

for profile in 0 1 2; do
    verilator --binary --timing --assert -Wall -j 2 --top-module tb_variants \
        -GPROFILE="$profile" -I"$shared" -I"$x87" --Mdir "$build_dir/tb_variants$profile" \
        "$shared"/intel_80386_{pkg,decode,divider,core}.sv \
        "$x87"/intel_8087{_alu,_trans,}.sv "$cpi/intel_80387_cpi.sv" \
        src/i486_reference{_cache,_cache_controller,}.sv "$sx/intel_80486sx.sv" "$amd/amd_am486dx.sv" \
        tb/tb_variants.sv
    "$build_dir/tb_variants$profile/Vtb_variants" "+rom=$build_dir/variant.hex" \
        "+cpuid=$(program_symbol cpuid_fault)" "+wait=$(program_symbol wait_fault)" \
        "+sx=$(program_symbol sx_fault)" "+halt=$(program_symbol after_halt)" \
        "+legacy=$(program_symbol legacy_word)" "+revised=$(program_symbol revised_word)"
done
