#!/usr/bin/env bash
set -euo pipefail

: "${LINUX12_BOOT_DISK:?Set LINUX12_BOOT_DISK to the archived Slackware 3.0 bare image}"
: "${LINUX12_ROOT_DISK:?Set LINUX12_ROOT_DISK to the archived Slackware 3.0 color.gz image}"
export LINUX12_BOOT_DISK=$(realpath "$LINUX12_BOOT_DISK")
export LINUX12_ROOT_DISK=$(realpath "$LINUX12_ROOT_DISK")

cd "$(dirname "$0")/../../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
testbench=system/linux_1_2_13/tb
shared=design/intel_80386/intel_80386dx/src
cpu486=design/i486_reference/src
cpi=design/intel_80387/intel_80387dx/src
x87=design/intel_8087/src
am5x86=design/amd_am5x86/amd_am5x86/src

as --32 "$testbench/init.S" -o "$build/init.o"
ld -m elf_i386 --no-warn-rwx-segments -N -o "$build/init" "$build/init.o"
as --32 "$testbench/reset.S" -o "$build/reset.o"
ld -m elf_i386 -e 0 -Ttext 0 --oformat binary -o "$build/reset.bin" "$build/reset.o"
cyrix=design/cyrix_cx486
as --32 --defsym CYRIX=1 "$testbench/reset.S" -o "$build/reset_cyrix.o"
ld -m elf_i386 -e 0 -Ttext 0 --oformat binary -o "$build/reset_cyrix.bin" "$build/reset_cyrix.o"
python3 system/linux_1_2_13/scripts/prepare_media.py \
    "$LINUX12_BOOT_DISK" "$LINUX12_ROOT_DISK" "$build/init" "$build"

# The directed variant ROM independently checks the public chip wrappers.
read -r -a profiles <<< "${LINUX12_CPUS:-386 486}"
for profile in "${profiles[@]}"; do
    variant=()
    media=$build
    extra=()
    case "$profile" in
        386|486) cpu=$profile ;;
        cx486dlc|cx486slc)
            cpu=4861
            [[ $profile == cx486slc ]] && cpu=4862
            media=$build/cyrix
            mkdir -p "$media"
            cp "$build"/{params.bin,kernel.bin,root.img} "$media"
            cp "$build/reset_cyrix.bin" "$media/reset.bin" ;;
        cx486dx) cpu=4863 ;;
        cx5x86|cx5x86wt)
            cpu=5861
            [[ $profile == cx5x86wt ]] && variant=("-GWRITE_BACK=1'b0")
            pipeline=design/intel_80486dx/src
            member=design/cyrix_cx5x86/cyrix_cx5x86
            extra=("$pipeline"/intel_80486dx{_prefetch,_write_buffer,_irq_gate,_task_switch,,_page_walk}.sv
                   "$member"/src/cyrix_cx5x86{_config,_bpu,_prefetch,_l1,}.sv
                   "$member/tb/cyrix_cx5x86_boot_bus.sv") ;;
        486a) cpu=486; variant=("-GA_STEP=1'b1") ;;
        486sx) cpu=486; variant=("-GRESET_ID=8'h20" "-GHAS_FPU=1'b0" "-GFIXED_ET=1'b1") ;;
        am486dx) cpu=486; variant=("-GRESET_ID=8'h11" "-GFIXED_ET=1'b1") ;;
        am5x86) cpu=486; variant=("-GAM5X86=1'b1") ;;
        am5x86wt) cpu=486; variant=("-GAM5X86=1'b1" "-GWRITE_BACK=1'b0") ;;
        *) printf 'Unknown Linux CPU profile %s\n' "$profile" >&2; exit 1 ;;
    esac
    printf 'Testing Linux 1.2.13 on %s\n' "$profile"
    verilator --binary --timing --assert -Wall -j 2 --top-module tb_linux -GCPU="$cpu" ${VFLAGS:-} \
        "${variant[@]}" -I"$shared" -I"$x87" --Mdir "$build/obj$profile" \
        "$shared"/intel_80386_{pkg,decode,divider,core,pfq}.sv "$shared"/intel_80386dx{,_bus}.sv \
        "$x87"/intel_8087{,_alu,_trans}.sv "$cpi/intel_80387_cpi.sv" \
        "$cpu486"/i486_reference{,_cache,_cache_controller}.sv \
        "$am5x86"/amd_am5x86_{pkg,cache,cache_controller,bus,clock,unit}.sv "$am5x86/amd_am5x86.sv" \
        "$cyrix"/common/src/cyrix_cx486_{config,cache,m05}.sv \
        "$cyrix/cyrix_cx486dlc/src/cyrix_cx486dlc.sv" \
        "$cyrix/cyrix_cx486slc/src/cyrix_cx486slc.sv" \
        "$cyrix/cyrix_cx486dx/src/cyrix_cx486dx.sv" \
        "$shared/intel_80386sx_bus.sv" "${extra[@]}" \
        design/i486_reference/tb/post_ata.sv "$testbench/tb_linux.sv"
    "$build/obj$profile/Vtb_linux" "+media=$media" "$@"
done
