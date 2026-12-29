#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
. scripts/core_sources.sh
as --32 tb/reset.S -o work/firmware.o
ld -melf_i386 -Ttext=0 -e 0 --oformat binary work/firmware.o -o work/reset.bin
verilator --cc --exe --build -j "${JOBS:-2}" --top-module p6_chip --Mdir work/reset \
    -O3 -Wall -Wno-UNUSEDPARAM --output-split 8000 -CFLAGS "-std=c++20 -O0" \
    "$@" $src src/p6_chip.sv tb/reset.cpp >work/build_reset.log 2>&1 || { tail -30 work/build_reset.log; exit 1; }
work/reset/Vp6_chip
