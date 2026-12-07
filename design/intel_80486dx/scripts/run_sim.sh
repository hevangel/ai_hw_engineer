#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
shared=../intel_80386/intel_80386dx/src
x87=../intel_8087/src
fpu=(-I"$x87" "$x87"/intel_8087{,_alu,_trans}.sv)

as --32 tb/pipeline_rom.s -o "$build/rom.o"
ld -m elf_i386 -Ttext=0 "$build/rom.o" -o "$build/rom.elf"
objcopy -O binary -j .text "$build/rom.elf" "$build/rom.bin"
od -An -v -tx1 "$build/rom.bin" > "$build/rom.hex"

symbol() {
    nm "$1" | awk -v name="$2" '$3 == name { print $1 }'
}

verilator --binary --timing --assert -Wall -j 2 --top-module tb_i486_pipeline \
    --Mdir "$build/obj" "$shared"/intel_80386_{pkg,decode,divider}.sv "${fpu[@]}" \
    src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,}.sv tb/tb_i486_pipeline.sv
for mode in normal invalid; do
    "$build/obj/Vtb_i486_pipeline" "+rom=$build/rom.hex" \
        "+nops=$(symbol "$build/rom.elf" warm_nops)" "+end_nops=$(symbol "$build/rom.elf" after_nops)" \
        "+end_adds=$(symbol "$build/rom.elf" after_adds)" "+halt=$(symbol "$build/rom.elf" halt)" "+$mode"
done

as --32 tb/cache_rom.s -o "$build/cache.o"
objcopy -O binary -j .text "$build/cache.o" "$build/cache.bin"
od -An -v -tx1 "$build/cache.bin" > "$build/cache.hex"

array=../i486_reference/src/i486_reference_cache.sv
verilator --binary --timing --assert -Wall -j 2 --top-module tb_i486_cached \
    --Mdir "$build/cached" "$shared"/intel_80386_{pkg,decode,divider}.sv "${fpu[@]}" "$array" \
    src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,,_l1,_page_walk,_cached}.sv tb/tb_i486_cached.sv
"$build/cached/Vtb_i486_cached" "+rom=$build/cache.hex"

verilator --binary --timing --assert -Wall -j 2 --top-module tb_i486_l1 \
    --Mdir "$build/l1" "$array" src/intel_80486dx_l1.sv tb/tb_i486_l1.sv
"$build/l1/Vtb_i486_l1"

verilator --binary --timing --assert -Wall -j 2 --top-module tb_i486_page_walk \
    --Mdir "$build/page_walk" src/intel_80486dx_page_walk.sv tb/tb_i486_page_walk.sv
"$build/page_walk/Vtb_i486_page_walk"

as --32 tb/interrupt_rom.s -o "$build/interrupt.o"
ld -m elf_i386 -Ttext=0 -e reset_entry "$build/interrupt.o" -o "$build/interrupt.elf"
objcopy -O binary -j .text "$build/interrupt.elf" "$build/interrupt.bin"
od -An -v -tx1 "$build/interrupt.bin" > "$build/interrupt.hex"
verilator --binary --timing --assert -Wall -j 2 --top-module tb_i486_interrupt \
    --Mdir "$build/interrupt" "$shared"/intel_80386_{pkg,decode,divider}.sv "${fpu[@]}" "$array" \
    src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,,_l1,_page_walk,_cached}.sv tb/tb_i486_interrupt.sv
"$build/interrupt/Vtb_i486_interrupt" "+rom=$build/interrupt.hex" \
    "+resume=$(symbol "$build/interrupt.elf" after_interrupt)" "+handler=$(symbol "$build/interrupt.elf" handler)" \
    "+stop=$(symbol "$build/interrupt.elf" stop)" "+finished=$(symbol "$build/interrupt.elf" finished)"

verilator --binary --timing --assert -Wall -j 2 --top-module tb_i486_irq_gate \
    --Mdir "$build/irq_gate" src/intel_80486dx_irq_gate.sv tb/tb_i486_irq_gate.sv
"$build/irq_gate/Vtb_i486_irq_gate"

verilator --binary --timing --assert -Wall -j 2 --top-module tb_i486_task_switch \
    --Mdir "$build/task_switch" src/intel_80486dx_task_switch.sv tb/tb_i486_task_switch.sv
"$build/task_switch/Vtb_i486_task_switch"
