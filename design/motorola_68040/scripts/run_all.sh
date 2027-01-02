#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$HERE/work/lint" "$HERE/work/obj"
echo '=== motorola_68040: lint ==='
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL --top-module motorola_68040 \
    "$HERE/src/motorola_68040.sv" > "$HERE/work/lint/rtl.log"
echo '=== motorola_68040: build & simulate ==='
verilator --cc --exe --build -j 0 --public-flat-rw -Wno-UNUSEDSIGNAL -O2 \
    --top-module motorola_68040 --Mdir "$HERE/work/obj" \
    "$HERE/src/motorola_68040.sv" "$HERE/tb/tb_m68040.cpp" -o Vmotorola_68040 >/dev/null
"$HERE/work/obj/Vmotorola_68040"
echo '=== motorola_68040 flow PASSED ==='
