#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
if [[ -n ${I486_VGA_ROM:-} && -z ${I486_POST_ROM:-} ]]; then
    printf '%s\n' "I486_VGA_ROM requires I486_POST_ROM" >&2
    exit 1
fi
if [[ -n ${I486_DOS_DISK:-} && -z ${I486_VGA_ROM:-} ]]; then
    printf '%s\n' "I486_DOS_DISK requires I486_VGA_ROM and I486_POST_ROM" >&2
    exit 1
fi
if [[ -n ${I486_WINDOWS_DISK:-} && -z ${I486_VGA_ROM:-} ]]; then
    printf '%s\n' "I486_WINDOWS_DISK requires I486_VGA_ROM and I486_POST_ROM" >&2
    exit 1
fi
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT
cache=src/i486_reference_cache.sv
controller=src/i486_reference_cache_controller.sv

run_test() {
    local top=$1
    shift
    verilator --binary --timing --assert -Wall --top-module "$top" \
        --Mdir "$build_dir/$top" "$@" "tb/$top.sv"
    "$build_dir/$top/V$top"
}

verilator --lint-only -Wall "$cache" "$controller"
run_test tb_top "$cache"
run_test tb_cache_controller "$cache" "$controller"
run_test tb_bus32 src/i486_reference_bus32.sv

shared=../intel_80386/intel_80386dx/src
cpi=../intel_80387/intel_80387dx/src
x87=../intel_8087/src
shared_rtl=(
    "$shared/intel_80386_pkg.sv"
    "$shared/intel_80386_decode.sv"
    "$shared/intel_80386_divider.sv"
    "$shared/intel_80386_core.sv"
    "$x87/intel_8087_alu.sv"
    "$x87/intel_8087_trans.sv"
    "$x87/intel_8087.sv"
    "$cpi/intel_80387_cpi.sv"
)
as --32 tb/reset_program.s -o "$build_dir/reset_program.o"
objcopy -O binary -j .text "$build_dir/reset_program.o" "$build_dir/reset_program.bin"
od -An -v -tx1 "$build_dir/reset_program.bin" > "$build_dir/reset_program.hex"
verilator --lint-only -Wall --top-module i486_reference -I"$shared" -I"$x87" \
    "${shared_rtl[@]}" "$cache" "$controller" src/i486_reference.sv
verilator --binary --timing --assert -Wall -j 2 --top-module tb_processor -I"$shared" -I"$x87" \
    --Mdir "$build_dir/tb_processor" "${shared_rtl[@]}" "$cache" "$controller" \
    src/i486_reference.sv src/i486_reference_bus32.sv tb/tb_processor.sv
"$build_dir/tb_processor/Vtb_processor" "+rom=$build_dir/reset_program.hex"
"$build_dir/tb_processor/Vtb_processor" "+rom=$build_dir/reset_program.hex" +native
"$build_dir/tb_processor/Vtb_processor" "+rom=$build_dir/reset_program.hex" +native +bus8
"$build_dir/tb_processor/Vtb_processor" "+rom=$build_dir/reset_program.hex" +native +bus16

verilator --lint-only -Wall --top-module i486_reference_native32 -I"$shared" -I"$x87" \
    "${shared_rtl[@]}" "$cache" "$controller" src/i486_reference.sv \
    src/i486_reference_bus32.sv src/i486_reference_native32.sv

as --32 tb/paging_program.s -o "$build_dir/paging.o"
ld -m elf_i386 -Ttext=0 --entry=0x6000 "$build_dir/paging.o" -o "$build_dir/paging.elf"
objcopy -O binary -j .text "$build_dir/paging.elf" "$build_dir/paging.bin"
od -An -v -tx1 "$build_dir/paging.bin" > "$build_dir/paging.hex"
program_symbol() {
    nm -n "$build_dir/paging.elf" | awk -v name="$1" '$3 == name { print $1 }'
}
verilator --binary --timing --assert -Wall -j 2 --top-module tb_paging -I"$shared" -I"$x87" \
    --Mdir "$build_dir/tb_paging" "${shared_rtl[@]}" "$cache" "$controller" \
    src/i486_reference.sv tb/tb_paging.sv
"$build_dir/tb_paging/Vtb_paging" "+rom=$build_dir/paging.hex" \
    "+pf=$(program_symbol pf_handler)" "+ac=$(program_symbol ac_handler)" \
    "+gp=$(program_symbol gp_handler)" "+user=$(program_symbol user_mode)"

as --32 tb/irq_program.s -o "$build_dir/irq.o"
objcopy -O binary -j .text "$build_dir/irq.o" "$build_dir/irq.bin"
od -An -v -tx1 "$build_dir/irq.bin" > "$build_dir/irq.hex"
verilator --binary --timing --assert -Wall -j 2 --top-module tb_irq -I"$shared" -I"$x87" \
    --Mdir "$build_dir/tb_irq" "${shared_rtl[@]}" "$cache" "$controller" \
    src/i486_reference.sv src/i486_reference_bus32.sv src/i486_reference_native32.sv tb/tb_irq.sv
"$build_dir/tb_irq/Vtb_irq" "+rom=$build_dir/irq.hex"

if [[ -n ${I486_POST_ROM:-} ]]; then
    expected_rom=ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62
    actual_rom=$(sha256sum -- "$I486_POST_ROM")
    if [[ ${actual_rom%% *} != "$expected_rom" ]]; then
        printf '%s\n' "I486_POST_ROM does not match the pinned Bochs legacy BIOS" >&2
        exit 1
    fi
    od -An -v -tx1 "$I486_POST_ROM" > "$build_dir/bochs-post.hex"
    post_args=("+rom=$build_dir/bochs-post.hex")
    if [[ -n ${I486_VGA_ROM:-} ]]; then
        expected_vga=157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37
        actual_vga=$(sha256sum -- "$I486_VGA_ROM")
        if [[ ${actual_vga%% *} != "$expected_vga" ]]; then
            printf '%s\n' "I486_VGA_ROM does not match the pinned Bochs VGA BIOS" >&2
            exit 1
        fi
        od -An -v -tx1 "$I486_VGA_ROM" > "$build_dir/bochs-vga.hex"
        post_args+=("+vga=$build_dir/bochs-vga.hex")
    fi
    dos_args=("${post_args[@]}")
    if [[ -n ${I486_DOS_DISK:-} ]]; then
        python3 scripts/prepare_dos_disk.py "$I486_DOS_DISK" "$build_dir/freedos.img"
        dos_args+=("+disk=$build_dir/freedos.img")
    fi
    verilator --binary --timing --assert -Wall -j 2 --top-module tb_post -I"$shared" -I"$x87" \
        --Mdir "$build_dir/tb_post" "${shared_rtl[@]}" "$cache" "$controller" \
        src/i486_reference.sv tb/post_ata.sv tb/post_vga_planes.sv tb/tb_post.sv
    "$build_dir/tb_post/Vtb_post" "${dos_args[@]}"
    if [[ -n ${I486_WINDOWS_DISK:-} ]]; then
        python3 -B scripts/prepare_windows_disk.py "$I486_WINDOWS_DISK" "$build_dir/windows.img"
        for cpu in 486 386; do
            verilator --binary --timing --assert -Wall -j 2 --top-module tb_post -GWINDOWS_DISK=1 -GCPU="$cpu" \
                -I"$shared" -I"$x87" --Mdir "$build_dir/tb_windows$cpu" \
                "${shared_rtl[@]}" "$shared"/intel_80386{_pfq,dx_bus,dx}.sv "$cache" "$controller" \
                src/i486_reference.sv tb/post_ata.sv tb/post_vga_planes.sv tb/tb_post.sv
            "$build_dir/tb_windows$cpu/Vtb_post" "${post_args[@]}" "+disk=$build_dir/windows.img"
        done
    fi
fi
