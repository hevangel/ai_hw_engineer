#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
shared=../intel_80386/intel_80386dx/src
cpi=../intel_80387/intel_80387dx/src
x87=../intel_8087/src

as --32 tb/reset_program.s -o "$build/reset.o"
objcopy -O binary -j .text "$build/reset.o" "$build/reset.bin"
verilator --cc --exe --build --assert -Wall -j 2 --top-module i486_reference \
    -I"$shared" -I"$x87" --Mdir "$build/obj" \
    "$shared"/intel_80386_{pkg,decode,divider,core}.sv \
    "$x87"/intel_8087{_alu,_trans,}.sv "$cpi/intel_80387_cpi.sv" \
    src/i486_reference{_cache,_cache_controller,}.sv "$PWD/host/trace.cpp"
"$build/obj/Vi486_reference" "$build/reset.bin" > "$build/trace.json"
objdump -D -b binary -mi8086 "$build/reset.bin" > "$build/disassembly.txt"
python3 host/serve.py "$build/trace.json" "$build/disassembly.txt" "$@"
