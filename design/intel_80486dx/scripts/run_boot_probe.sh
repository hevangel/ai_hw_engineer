#!/usr/bin/env bash
set -euo pipefail
: "${I486_LINUX_RESET:?Set I486_LINUX_RESET to the Linux fixture reset.bin}"
: "${I486_LINUX_KERNEL:?Set I486_LINUX_KERNEL to the prepared Linux kernel.bin}"
: "${I486_POST_ROM:?Set I486_POST_ROM to the Bochs legacy BIOS ROM}"
I486_LINUX_RESET=$(realpath "$I486_LINUX_RESET")
I486_LINUX_KERNEL=$(realpath "$I486_LINUX_KERNEL")
I486_POST_ROM=$(realpath "$I486_POST_ROM")
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
shared=../intel_80386/intel_80386dx/src
x87=../intel_8087/src
fpu=(-I"$x87" "$x87"/intel_8087{,_alu,_trans}.sv)

verilator --binary --timing --assert -Wall -j 2 --top-module tb_i486_boot_probe \
    --Mdir "$build/obj" "$shared"/intel_80386_{pkg,decode,divider}.sv "${fpu[@]}" \
    ../i486_reference/src/i486_reference_cache.sv \
    src/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,,_l1,_page_walk,_cached}.sv tb/tb_i486_boot_probe.sv

result=0
ulimit -c 0
"$build/obj/Vtb_i486_boot_probe" +profile=linux "+rom=$I486_LINUX_RESET" \
    "+kernel=$I486_LINUX_KERNEL" "$@" || result=1
"$build/obj/Vtb_i486_boot_probe" +profile=windows "+rom=$I486_POST_ROM" "$@" || result=1
exit "$result"
