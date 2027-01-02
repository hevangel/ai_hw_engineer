#!/usr/bin/env bash
# Keep the ROMs and generated files apart from the Pentium Pro fixtures.
set -euo pipefail
cd "$(dirname "$0")/../../pentium_pro"
mkdir -p work/sl264/work
. scripts/core_sources.sh
verilator --cc --exe --build -j "${JOBS:-2}" --top-module p6_chip --Mdir work/sl264/obj \
    -O3 -Wall -Wno-UNUSEDPARAM --output-split 8000 -CFLAGS "-std=c++20 -O1 -DPENTIUM_II" -MAKEFLAGS "OPT_FAST=-O1" \
    -DPENTIUM_II ../pentium_ii/src/p2_mmx_{alu,exec}.sv $src src/p6_mp.sv src/p6_chip.sv tb/reset.cpp \
    >work/sl264/build.log 2>&1 || { tail -30 work/sl264/build.log; exit 1; }
as --32 --defsym SL264=1 --defsym SIGNATURE=0x633 --defsym CACHE_ID=0x0c040843 tb/reset.S -o work/sl264/rom.o
cd work/sl264
ld -melf_i386 -Ttext=0 -e 0 --oformat binary rom.o -o work/reset_cpuid.bin
cp work/reset_cpuid.bin work/reset.bin
obj/Vp6_chip +cpuid
obj/Vp6_chip +cpuid +timing
obj/Vp6_chip +ap

build_rom() {
    local name=$1
    shift
    as --32 --defsym SL264=1 --defsym SIGNATURE=0x633 "$@" ../../tb/reset.S -o rom.o
    ld -melf_i386 -Ttext=0 -e 0 --oformat binary rom.o -o "work/reset_$name.bin"
}
build_rom wb --defsym WB_LOCK=1
build_rom split --defsym WB_LOCK=1 --defsym WB_SPLIT=1
for prefix in wb wb-split; do
    for test in lock contend retry defer; do
        obj/Vp6_chip "+$prefix-$test"
    done
done
build_rom pressure --defsym WB_LOCK=1 --defsym WB_PRESSURE=1
obj/Vp6_chip +wb-pressure
build_rom atomic --defsym ATOMIC=1
obj/Vp6_chip +atomic
build_rom hard --defsym HARD_TEST=1
obj/Vp6_chip +hard
obj/Vp6_chip +deferred-hard
for kind in 0 1 4 5; do
    for high in 0 1; do
        build_rom "mixed_${kind}_$high" --defsym MIXED_TYPE="$kind" --defsym MIXED_HIGH="$high"
        obj/Vp6_chip +mixed "$kind" "$high"
        build_rom "pressure_${kind}_$high" --defsym MIXED_TYPE="$kind" --defsym MIXED_HIGH="$high" --defsym WB_PRESSURE=1
        obj/Vp6_chip +mixed-pressure "$kind" "$high"
        for fault in retry defer late; do
            obj/Vp6_chip +mixed-pressure "$kind" "$high" "$fault"
        done
    done
done

# Negative controls must stop before the full four-transfer handshake.
mkdir -p control/work
for test in '0x617 0x0c040843 0' '0x633 0x06040a43 1'; do
    read -r signature descriptors transfers <<< "$test"
    as --32 --defsym SL264=1 --defsym SIGNATURE="$signature" --defsym CACHE_ID="$descriptors" \
        ../../tb/reset.S -o control/rom.o
    (
        cd control
        ld -melf_i386 -Ttext=0 -e 0 --oformat binary rom.o -o work/reset_cpuid.bin
        log="reject-$signature.log"
        if ../obj/Vp6_chip +cpuid >"$log"; then
            echo "Unexpected pass with signature $signature and descriptors $descriptors" >&2
            exit 1
        fi
        grep -q "^FAIL: reset through protected mode, 0 locks, $transfers transfers, .*vector 200 " "$log"
        echo "PASS rejected signature/descriptor combination $signature/$descriptors"
    )
done
