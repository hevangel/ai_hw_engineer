#!/usr/bin/env bash
# Lint and simulate the Cx486SLC and Cx486DLC pin tops and the shared front end.
set -euo pipefail
cd "$(dirname "$0")/../../.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
core=intel_80386/intel_80386dx/src
common=cyrix_cx486/common

as --32 "$common/tb/m05_program.s" -o "$build/m05.o"
ld -m elf_i386 -Ttext=0 "$build/m05.o" -o "$build/m05.elf"
objcopy -O binary -j .text "$build/m05.elf" "$build/m05.bin"
od -An -v -tx1 -w1 "$build/m05.bin" > "$build/m05.hex"

for member in dlc slc; do
    define=()
    [ "$member" = slc ] && define=(-DSLC)
    verilator --binary --timing --assert -Wall -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL -j 4 --top-module tb_m05 \
        "${define[@]}" -I"$core" --Mdir "$build/$member" \
        "$core"/intel_80386_{pkg,decode,divider,core,pfq}.sv \
        "$core"/intel_80386{dx,sx}_bus.sv \
        "$common"/src/cyrix_cx486_{config,cache,m05}.sv \
        "cyrix_cx486/cyrix_cx486$member/src/cyrix_cx486$member.sv" \
        "$common/tb/tb_m05.sv" > "$build/$member.log" 2>&1 || { cat "$build/$member.log"; exit 1; }
    echo "== Cx486${member^^}"
    "$build/$member/Vtb_m05" "+rom=$build/m05.hex"
done

# Random front-end traffic against the data-sheet reference model.
for variant in 0 1; do
    member=dlc
    [ "$variant" = 1 ] && member=slc
    verilator --binary --timing --assert -Wno-fatal -j 4 --top-module tb_m05_front \
        -GVARIANT="$variant" --Mdir "$build/front$member" \
        "$common"/src/cyrix_cx486_{config,cache,m05}.sv "$common/tb/tb_m05_front.sv" \
        > "$build/front$member.log" 2>&1 || { cat "$build/front$member.log"; exit 1; }
    for seed in 1 2 3 4 5; do
        uv run --no-project python "$common/tb/m05_oracle.py" "$member" "$seed" 40000 \
            > "$build/vectors.txt"
        echo "== Cx486${member^^} front end, seed $seed"
        "$build/front$member/Vtb_m05_front" "+vectors=$build/vectors.txt"
    done
done
