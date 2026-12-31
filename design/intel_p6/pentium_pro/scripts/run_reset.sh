#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
. scripts/core_sources.sh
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
as --32 --defsym HARD_TEST=1 tb/reset.S -o work/firmware_hard.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware_hard.o -o work/reset_hard.bin
verilator --cc --exe --build -j "${JOBS:-2}" --top-module p6_chip --Mdir work/reset \
    -O3 -Wall -Wno-UNUSEDPARAM --output-split 8000 -CFLAGS "-std=c++20 -O1" -MAKEFLAGS "OPT_FAST=-O1" \
    "$@" $src src/p6_mp.sv src/p6_chip.sv tb/reset.cpp >work/build_reset.log 2>&1 || { tail -30 work/build_reset.log; exit 1; }
work/reset/Vp6_chip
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
