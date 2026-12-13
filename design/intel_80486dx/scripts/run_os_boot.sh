#!/usr/bin/env bash
set -euo pipefail
: "${LINUX12_BOOT_DISK:?Set LINUX12_BOOT_DISK to the Slackware 3.0 bare image}"
: "${LINUX12_ROOT_DISK:?Set LINUX12_ROOT_DISK to the Slackware 3.0 color.gz image}"
: "${I486_POST_ROM:?Set I486_POST_ROM to the pinned Bochs legacy BIOS}"
: "${I486_VGA_ROM:?Set I486_VGA_ROM to the pinned Bochs VGA BIOS}"
: "${I486_WINDOWS_DISK:?Set I486_WINDOWS_DISK to the pinned PC DOS/Windows disk JSON}"
LINUX12_BOOT_DISK=$(realpath "$LINUX12_BOOT_DISK")
LINUX12_ROOT_DISK=$(realpath "$LINUX12_ROOT_DISK")
I486_POST_ROM=$(realpath "$I486_POST_ROM")
I486_VGA_ROM=$(realpath "$I486_VGA_ROM")
I486_WINDOWS_DISK=$(realpath "$I486_WINDOWS_DISK")
cd "$(dirname "$0")/../../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
ulimit -c 0

linux=system/linux_1_2_13
reference=design/i486_reference
pipeline=design/intel_80486dx
shared=design/intel_80386/intel_80386dx/src
x87=design/intel_8087/src
common=(
    -I"$x87" "$x87"/intel_8087{,_alu,_trans}.sv
    "$shared"/intel_80386_{pkg,decode,divider}.sv
    "$reference/src/i486_reference_cache.sv"
    "$pipeline"/src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,,_l1,_page_walk,_cached}.sv
    "$pipeline/tb/i486_boot_bus.sv"
    "$reference/tb/post_ata.sv"
)

as --32 "$linux/tb/init.S" -o "$build/init.o"
ld -m elf_i386 --no-warn-rwx-segments -N -o "$build/init" "$build/init.o"
as --32 "$linux/tb/reset.S" -o "$build/reset.o"
ld -m elf_i386 -e 0 -Ttext 0 --oformat binary -o "$build/reset.bin" "$build/reset.o"
python3 "$linux/scripts/prepare_media.py" "$LINUX12_BOOT_DISK" "$LINUX12_ROOT_DISK" "$build/init" "$build"

printf '%s  %s\n' \
    ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62 "$I486_POST_ROM" \
    157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37 "$I486_VGA_ROM" |
    sha256sum --check --status
od -An -v -tx1 "$I486_POST_ROM" > "$build/post.hex"
od -An -v -tx1 "$I486_VGA_ROM" > "$build/vga.hex"
python3 -B "$reference/scripts/prepare_windows_disk.py" "$I486_WINDOWS_DISK" "$build/windows.img"

result=0
verilator --binary --timing --assert -Wall -j 2 --top-module tb_linux -GCPU=80486 \
    --Mdir "$build/linux" "${common[@]}" "$linux/tb/tb_linux.sv" &&
    "$build/linux/Vtb_linux" "+media=$build" "$@" || result=1
verilator --binary --timing --assert -Wall -j 2 --top-module tb_post -GCPU=80486 -GWINDOWS_DISK=1 \
    --Mdir "$build/windows" "${common[@]}" -I"$shared" \
    "$shared"/intel_80386{_core,_pfq,dx_bus,dx}.sv \
    "$reference/tb/post_vga_planes.sv" "$reference/tb/tb_post.sv" &&
    "$build/windows/Vtb_post" "+rom=$build/post.hex" "+vga=$build/vga.hex" "+disk=$build/windows.img" "$@" ||
    result=1
exit "$result"
