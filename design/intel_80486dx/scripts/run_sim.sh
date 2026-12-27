#!/usr/bin/env bash
# Build and run every pipeline bench, up to three at a time.
# Usage: run_sim.sh [bench ...] with names from the list at the end.
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
shared=../intel_80386/intel_80386dx/src
x87=../intel_8087/src
cpu=(-I"$x87" "$x87"/intel_8087{,_alu,_trans}.sv "$shared"/intel_80386_{pkg,decode,divider}.sv
     src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,}.sv)
array=../i486_reference/src/i486_reference_cache.sv
cached=("${cpu[@]}" "$array" src/intel_80486dx{_l1,_page_walk,_cached}.sv)

symbol() {
    nm "$1" | awk -v name="$2" '$3 == name { print $1 }'
}
rom() {     # assemble tb/<source>.s into $build/<source>.{elf,hex}
    as --32 "tb/$1.s" -o "$build/$1.o"
    ld -m elf_i386 -Ttext=0 -e 0 "$build/$1.o" -o "$build/$1.elf"
    objcopy -O binary -j .text "$build/$1.elf" "$build/$1.bin"
    od -An -v -tx1 "$build/$1.bin" > "$build/$1.hex"
}
compile() { # top module, then its sources
    verilator --binary --timing --assert -Wall -j 2 --top-module "$1" --Mdir "$build/$1" \
        "${@:2}" "tb/$1.sv"
}

pipeline() {
    rom pipeline_rom
    local elf="$build/pipeline_rom.elf"
    compile tb_i486_pipeline "${cpu[@]}"
    for mode in normal invalid; do
        "$build/tb_i486_pipeline/Vtb_i486_pipeline" "+rom=$build/pipeline_rom.hex" \
            "+nops=$(symbol "$elf" warm_nops)" "+end_nops=$(symbol "$elf" after_nops)" \
            "+end_adds=$(symbol "$elf" after_adds)" "+halt=$(symbol "$elf" halt)" "+$mode"
    done
}
cached() {
    rom cache_rom
    compile tb_i486_cached "${cached[@]}"
    "$build/tb_i486_cached/Vtb_i486_cached" "+rom=$build/cache_rom.hex"
}
l1() {
    compile tb_i486_l1 "$array" src/intel_80486dx_l1.sv
    "$build/tb_i486_l1/Vtb_i486_l1"
}
interrupt() {
    rom interrupt_rom
    local elf="$build/interrupt_rom.elf"
    compile tb_i486_interrupt "${cached[@]}"
    "$build/tb_i486_interrupt/Vtb_i486_interrupt" "+rom=$build/interrupt_rom.hex" \
        "+resume=$(symbol "$elf" after_interrupt)" "+handler=$(symbol "$elf" handler)" \
        "+stop=$(symbol "$elf" stop)" "+finished=$(symbol "$elf" finished)"
}
fpu() {
    rom fpu_rom
    compile tb_i486_fpu "${cached[@]}"
    "$build/tb_i486_fpu/Vtb_i486_fpu" "+rom=$build/fpu_rom.hex" "+stop=$(symbol "$build/fpu_rom.elf" stop)"
}
unit() {    # bench of one module with no program
    compile "tb_i486_$1" "src/intel_80486dx_$1.sv"
    "$build/tb_i486_$1/Vtb_i486_$1"
}
page_walk() { unit page_walk; }
irq_gate() { unit irq_gate; }
task_switch() { unit task_switch; }

benches=("$@")
[ $# -gt 0 ] || benches=(interrupt fpu cached pipeline page_walk irq_gate task_switch l1)
for bench in "${benches[@]}"; do
    [ "$(type -t "$bench")" = function ] || { printf 'unknown bench: %s\n' "$bench" >&2; exit 2; }
done
for bench in "${benches[@]}"; do
    while [ "$(jobs -pr | wc -l)" -ge 3 ]; do wait -n || true; done
    (
        # errexit stays active here because the subshell is not part of a condition.
        "$bench" > "$build/$bench.log" 2>&1
        touch "$build/$bench.ok"
    ) &
done
wait
result=0
for bench in "${benches[@]}"; do
    if [ -e "$build/$bench.ok" ]; then
        grep '^PASS' "$build/$bench.log"
    else
        printf 'FAIL: %s\n' "$bench"
        tail -n 30 "$build/$bench.log"
        result=1
    fi
done
exit "$result"
