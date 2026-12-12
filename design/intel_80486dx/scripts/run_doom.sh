#!/usr/bin/env bash
set -euo pipefail

: "${I486_POST_ROM:?Set I486_POST_ROM to the pinned Bochs legacy BIOS}"
: "${I486_VGA_ROM:?Set I486_VGA_ROM to the pinned Bochs VGA BIOS}"
: "${I486_DOOM_DISK:?Set I486_DOOM_DISK to a bootable PC DOS Doom disk}"
if [[ $# != 1 ]]; then
    printf 'Usage: %s OUTPUT_DIRECTORY\n' "$0" >&2
    exit 2
fi

I486_POST_ROM=$(realpath "$I486_POST_ROM")
I486_VGA_ROM=$(realpath "$I486_VGA_ROM")
I486_DOOM_DISK=$(realpath "$I486_DOOM_DISK")
mkdir -p "$1"
output=$(realpath "$1")
if ! (set -o noclobber; : > "$output/run.log") 2>/dev/null; then
    printf 'Choose a new output directory to preserve the existing run.\n' >&2
    exit 2
fi

cd "$(dirname "$0")/../../.."
build=
finish() {
    local status=$?
    if (( status != 0 )); then
        printf 'Simulation failed (exit %s)\n' "$status" >> "$output/run.log"
    fi
    if [[ -n $build ]]; then
        rm -rf "$build"
    fi
}
trap finish EXIT
build=$(mktemp -d)
ulimit -c 0

printf '%s  %s\n' \
    ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62 "$I486_POST_ROM" \
    157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37 "$I486_VGA_ROM" |
    sha256sum --check
od -An -v -tx1 "$I486_POST_ROM" > "$build/post.hex"
od -An -v -tx1 "$I486_VGA_ROM" > "$build/vga.hex"

reference=design/i486_reference
pipeline=design/intel_80486dx
shared=design/intel_80386/intel_80386dx/src
x87=design/intel_8087/src
verilator --binary --timing --assert -Wall -j 2 --top-module tb_post \
    -GCPU=80486 "-GDOOM=1'b1" --Mdir "$build/obj" -MAKEFLAGS OPT_FAST=-O3 \
    -I"$x87" -I"$shared" "$x87"/intel_8087{,_alu,_trans}.sv \
    "$shared"/intel_80386_{pkg,decode,divider}.sv \
    "$shared"/intel_80386{_core,_pfq,dx_bus,dx}.sv \
    "$reference/src/i486_reference_cache.sv" \
    "$pipeline"/src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,,_l1,_page_walk,_cached}.sv \
    "$pipeline/tb/i486_boot_bus.sv" "$reference"/tb/{post_ata,post_vga_planes,tb_post}.sv

stdbuf -oL "$build/obj/Vtb_post" "+rom=$build/post.hex" "+vga=$build/vga.hex" \
    "+disk=$I486_DOOM_DISK" "+frame=$output/frame" \
    "+max_cycles=${I486_DOOM_MAX_CYCLES:-600000000}" 2>&1 | tee "$output/run.log"
