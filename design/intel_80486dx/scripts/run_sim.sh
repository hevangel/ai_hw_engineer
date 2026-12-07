#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
shared=../intel_80386/intel_80386dx/src

as --32 tb/pipeline_rom.s -o "$build/rom.o"
ld -m elf_i386 -Ttext=0 "$build/rom.o" -o "$build/rom.elf"
objcopy -O binary -j .text "$build/rom.elf" "$build/rom.bin"
od -An -v -tx1 "$build/rom.bin" > "$build/rom.hex"

symbol() {
    nm "$build/rom.elf" | awk -v name="$1" '$3 == name { print $1 }'
}

verilator --binary --timing --assert -Wall -j 2 --top-module tb_i486_pipeline \
    --Mdir "$build/obj" "$shared"/intel_80386_{pkg,decode}.sv \
    src/intel_80486dx{_prefetch,_write_buffer,}.sv tb/tb_i486_pipeline.sv
for mode in normal invalid; do
    "$build/obj/Vtb_i486_pipeline" "+rom=$build/rom.hex" \
        "+nops=$(symbol warm_nops)" "+end_nops=$(symbol after_nops)" \
        "+end_adds=$(symbol after_adds)" "+halt=$(symbol halt)" "+$mode"
done
