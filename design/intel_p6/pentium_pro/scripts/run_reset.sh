#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Exercise both L2 sizes and queue depths. Finish with the default
# package so run_freedos.sh --package uses the usual configuration.
mkdir -p work
if [[ ${1:-} == --matrix ]]; then
    shift
    for size in 512 256; do
        for depth in 1 4; do
            echo "L2 $size KiB, IOQ $depth"
            log="work/reset-$size-$depth.log"
            bash scripts/run_reset.sh "$@" -GL2_KB="$size" -GIOQ="$depth" | tee "$log"
            # A serialized run alone would miss the simultaneous stall case.
            overlap=0
            if ((depth == 4)); then overlap=16; fi
            if [[ $(grep -Fxc "Concurrent direct and writeback stalls: $overlap clocks" "$log") != 8 ]]; then
                echo "Expected $overlap concurrent stall clocks in all eight mixed eviction cases" >&2
                exit 1
            fi
            # A long deferral lets the victim drain even at depth four.
            for fault in retry defer late; do
                expected=$overlap
                case "$fault" in
                    retry) clocks='1[78]' ;;
                    defer) clocks=12 ;;
                    late) clocks=96; expected=0 ;;
                esac
                pattern="Mixed $fault: $clocks clocks to first data, $expected concurrent stalls"
                if [[ $(grep -Exc "$pattern" "$log") != 8 ]]; then
                    echo "Unexpected $fault timing at L2=$size IOQ=$depth" >&2
                    exit 1
                fi
            done
        done
    done
    exit 0
fi
. scripts/core_sources.sh
# Independent V2 table 11-10 expectations for the package being built.
cache_id=0x06040a42
for arg in "$@"; do
    case "$arg" in
        -GL2_KB=256) cache_id=0x06040a42 ;;
        -GL2_KB=512) cache_id=0x06040a43 ;;
        -GL2_KB=*) echo "Unsupported L2 configuration: $arg" >&2; exit 2 ;;
    esac
done
as --32 --defsym CACHE_ID="$cache_id" tb/reset.S -o work/firmware_cpuid.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_cpuid.o -o work/reset_cpuid.bin
as --32 tb/reset.S -o work/firmware.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware.o -o work/reset.bin
as --32 --defsym ATOMIC=1 tb/reset.S -o work/firmware_atomic.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_atomic.o -o work/reset_atomic.bin
as --32 --defsym PAIR=1 tb/reset.S -o work/firmware_pair.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_pair.o -o work/reset_pair.bin
as --32 --defsym INIT_TEST=1 tb/reset.S -o work/firmware_init.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_init.o -o work/reset_init.bin
as --32 --defsym INIT_TEST=1 --defsym INIT_LOCK=1 tb/reset.S -o work/firmware_init_lock.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_init_lock.o -o work/reset_init_lock.bin
as --32 --defsym INIT_TEST=1 --defsym INIT_FAULT=1 tb/reset.S -o work/firmware_init_fault.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_init_fault.o -o work/reset_init_fault.bin
as --32 --defsym INTA_TEST=1 tb/reset.S -o work/firmware_inta.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_inta.o -o work/reset_inta.bin
as --32 --defsym INTA_TEST=1 --defsym EXTINT_TEST=1 tb/reset.S -o work/firmware_extint.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_extint.o -o work/reset_extint.bin
as --32 --defsym WB_LOCK=1 tb/reset.S -o work/firmware_wb.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_wb.o -o work/reset_wb.bin
as --32 --defsym WB_LOCK=1 --defsym WB_SPLIT=1 tb/reset.S -o work/firmware_split.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_split.o -o work/reset_split.bin
for kind in 0 1 4 5; do
    for high in 0 1; do
        as --32 --defsym MIXED_TYPE="$kind" --defsym MIXED_HIGH="$high" --defsym WB_PRESSURE=1 tb/reset.S -o work/firmware_mixed.o
        ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_mixed.o -o "work/reset_pressure_${kind}_$high.bin"
        as --32 --defsym MIXED_TYPE="$kind" --defsym MIXED_HIGH="$high" tb/reset.S -o work/firmware_mixed.o
        ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_mixed.o -o "work/reset_mixed_${kind}_$high.bin"
    done
done
as --32 --defsym WB_LOCK=1 --defsym WB_PRESSURE=1 tb/reset.S -o work/firmware_pressure.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_pressure.o -o work/reset_pressure.bin
as --32 --defsym HARD_TEST=1 tb/reset.S -o work/firmware_hard.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_hard.o -o work/reset_hard.bin
verilator --cc --exe --build -j "${JOBS:-2}" --top-module p6_chip --Mdir work/reset \
    -O3 -Wall -Wno-UNUSEDPARAM --output-split 8000 -CFLAGS "-std=c++20 -O1" -MAKEFLAGS "OPT_FAST=-O1" \
    "$@" $src src/p6_mp.sv src/p6_chip.sv tb/reset.cpp >work/build_reset.log 2>&1 || { tail -30 work/build_reset.log; exit 1; }
work/reset/Vp6_chip
work/reset/Vp6_chip +cpuid
work/reset/Vp6_chip +atomic
work/reset/Vp6_chip +ap
work/reset/Vp6_chip +ap-early
work/reset/Vp6_chip +pair
work/reset/Vp6_chip +elect
work/reset/Vp6_chip +init-pin
work/reset/Vp6_chip +init-ipi
work/reset/Vp6_chip +ap-reinit
work/reset/Vp6_chip +init-io
work/reset/Vp6_chip +init-lock
work/reset/Vp6_chip +inta
work/reset/Vp6_chip +extint
work/reset/Vp6_chip +hard
work/reset/Vp6_chip +deferred-hard
work/reset/Vp6_chip +init-fault
work/reset/Vp6_chip +wb-lock
work/reset/Vp6_chip +wb-contend
work/reset/Vp6_chip +wb-retry
work/reset/Vp6_chip +wb-defer
work/reset/Vp6_chip +wb-split-lock
work/reset/Vp6_chip +wb-split-contend
work/reset/Vp6_chip +wb-split-retry
work/reset/Vp6_chip +wb-split-defer
for kind in 0 1 4 5; do
    for high in 0 1; do
        work/reset/Vp6_chip +mixed "$kind" "$high"
        work/reset/Vp6_chip +mixed-pressure "$kind" "$high"
        for fault in retry defer late; do
            work/reset/Vp6_chip +mixed-pressure "$kind" "$high" "$fault"
        done
    done
done
work/reset/Vp6_chip +wb-pressure
